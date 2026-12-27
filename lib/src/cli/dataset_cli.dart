import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:exercise_player_3d/src/format/anatomy_parser.dart';
import 'package:exercise_player_3d/src/models/body_anatomy.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// Runs an external CLI command and returns its [ProcessResult].
typedef ProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Anatomical sex variants supported by the dataset `fetch` command.
enum DatasetSex {
  /// Fetch only male clips and `skins/male.jpg`.
  male('male'),

  /// Fetch only female clips and `skins/female.jpg`.
  female('female'),

  /// Fetch both male and female clips and skins.
  both('both');

  const DatasetSex(this.key);

  /// Wire identifier matching CLI flag values.
  final String key;

  /// Concrete sex keys expanded from this selection.
  List<String> get keys => switch (this) {
        DatasetSex.male => const ['male'],
        DatasetSex.female => const ['female'],
        DatasetSex.both => const ['male', 'female'],
      };
}

/// Supported remote object storage providers for the `upload` subcommand.
enum UploadProvider {
  /// Amazon S3 (`aws s3 sync` / `aws s3 cp`).
  s3('s3'),

  /// Cloudflare R2 (`aws s3 sync` / `aws s3 cp` with `--endpoint-url`).
  r2('r2'),

  /// Google Cloud Storage (`gcloud storage rsync` / `gcloud storage cp`).
  gcs('gcs'),

  /// Firebase Storage backed by GCS (`gcloud storage rsync` / `gcloud storage cp`).
  firebase('firebase');

  const UploadProvider(this.key);

  /// CLI identifier for `--provider`.
  final String key;
}

/// Parsed options for the `fetch` subcommand.
class FetchOptions {
  /// Creates [FetchOptions].
  const FetchOptions({
    required this.fetchAll,
    required this.exerciseIds,
    required this.sex,
    required this.outDir,
    required this.baseUrl,
    required this.force,
    this.includeAnatomy = false,
    this.showHelp = false,
  });

  /// Parses CLI [args] for `fetch`.
  ///
  /// Throws [FormatException] on unknown flags, missing/invalid values, or
  /// missing/conflicting selection flags.
  factory FetchOptions.parse(List<String> args) {
    var fetchAll = false;
    final exerciseIds = <String>{};
    var hasExercisesFlag = false;
    var sex = DatasetSex.both;
    String? outDir;
    var baseUrl = defaultBaseUrl;
    var force = false;
    var includeAnatomy = false;

    for (var i = 0; i < args.length; i++) {
      final raw = args[i];
      if (raw == '--help' || raw == '-h') {
        return const FetchOptions(
          fetchAll: false,
          exerciseIds: <String>[],
          sex: DatasetSex.both,
          outDir: '',
          baseUrl: defaultBaseUrl,
          force: false,
          showHelp: true,
        );
      }

      final parsedFlag = _splitFlag(raw);
      final flag = parsedFlag.flag;

      String takeValue() => _takeFlagValue(args, i, parsedFlag, () => i++);

      switch (flag) {
        case '--all':
          _rejectInline(flag, parsedFlag.inlineValue);
          fetchAll = true;
        case '--exercises':
          hasExercisesFlag = true;
          final value = takeValue();
          final parts = value.split(',');
          for (final part in parts) {
            final trimmed = part.trim();
            if (trimmed.isEmpty) {
              throw FormatException(
                'Invalid --exercises value "$value": exercise ID must not be empty.',
              );
            }
            exerciseIds.add(trimmed);
          }
        case '--sex':
          sex = _parseEnum(takeValue(), DatasetSex.values, '--sex');
        case '--out':
          final value = takeValue().trim();
          if (value.isEmpty) {
            throw const FormatException(
              'Invalid --out value: directory path must not be empty.',
            );
          }
          outDir = value;
        case '--base-url':
          baseUrl = _validateHttpUri(takeValue(), '--base-url').toString();
        case '--force':
          _rejectInline(flag, parsedFlag.inlineValue);
          force = true;
        case '--anatomy':
          _rejectInline(flag, parsedFlag.inlineValue);
          includeAnatomy = true;
        default:
          throw FormatException(
            flag.startsWith('-')
                ? 'Unknown option: $flag'
                : 'Unexpected positional argument: $raw',
          );
      }
    }

    if (fetchAll && hasExercisesFlag) {
      throw const FormatException(
        'Conflicting flags: specify either --exercises or --all, not both.',
      );
    }
    if (!fetchAll && !hasExercisesFlag) {
      throw const FormatException(
        'Must specify one of --exercises <id1,id2,...> or --all.',
      );
    }
    if (outDir == null) {
      throw const FormatException('Missing required option: --out <dir>.');
    }

    return FetchOptions(
      fetchAll: fetchAll,
      exerciseIds: List<String>.unmodifiable(exerciseIds),
      sex: sex,
      outDir: outDir,
      baseUrl: _normalizeBaseUri(Uri.parse(baseUrl)).toString(),
      force: force,
      includeAnatomy: includeAnatomy,
    );
  }

  /// Default companion dataset base URL.
  static const String defaultBaseUrl =
      'https://raw.githubusercontent.com/lerpof/exercise_player_3d_data/main/data/';

  /// Usage text for `fetch --help`.
  static const String usage = '''
Usage: dart run exercise_player_3d:dataset fetch [options]

Selection (required):
  --exercises <id1,id2,...>   Fetch specific exercise IDs (repeatable or comma-separated)
  --all                       Fetch every exercise in catalog.json

Options:
  --sex <male|female|both>    Anatomical variants to fetch (default: both)
  --out <dir>                 Output dataset directory (required)
  --base-url <url>            Dataset base URL (default: $defaultBaseUrl)
  --anatomy                   Include anatomy/<sex>.{json,bin} (download or derive locally)
  --force                     Re-download and overwrite existing files
  -h, --help                  Show this help text and exit
''';

  /// Whether `--all` was passed.
  final bool fetchAll;

  /// Explicit exercise IDs when [fetchAll] is false.
  final List<String> exerciseIds;

  /// Sex variant selection.
  final DatasetSex sex;

  /// Destination local directory.
  final String outDir;

  /// Normalized trailing-slash base URL.
  final String baseUrl;

  /// Whether to re-download existing files.
  final bool force;

  /// Whether `--anatomy` was requested to synthesize anatomy maps if absent remotely.
  final bool includeAnatomy;

  /// Whether `--help` / `-h` was requested.
  final bool showHelp;
}

/// Parsed options for the `build-anatomy` subcommand.
class BuildAnatomyOptions {
  /// Creates [BuildAnatomyOptions].
  const BuildAnatomyOptions({
    required this.dir,
    required this.sex,
    required this.rigPrefix,
    required this.force,
    this.showHelp = false,
  });

  /// Parses CLI [args] for `build-anatomy`.
  ///
  /// Throws [FormatException] on unknown flags or missing/invalid values.
  factory BuildAnatomyOptions.parse(List<String> args) {
    String? dir;
    var sex = DatasetSex.both;
    var rigPrefix = defaultRigPrefix;
    var force = false;

    for (var i = 0; i < args.length; i++) {
      final raw = args[i];
      if (raw == '--help' || raw == '-h') {
        return const BuildAnatomyOptions(
          dir: '',
          sex: DatasetSex.both,
          rigPrefix: defaultRigPrefix,
          force: false,
          showHelp: true,
        );
      }

      final parsedFlag = _splitFlag(raw);
      final flag = parsedFlag.flag;
      String takeValue() => _takeFlagValue(args, i, parsedFlag, () => i++);

      switch (flag) {
        case '--dir':
          final value = takeValue().trim();
          if (value.isEmpty) {
            throw const FormatException(
              'Invalid --dir value: directory path must not be empty.',
            );
          }
          dir = value;
        case '--sex':
          sex = _parseEnum(takeValue(), DatasetSex.values, '--sex');
        case '--rig-prefix':
          final value = takeValue().trim();
          rigPrefix = _validateSafeId(value, '--rig-prefix');
        case '--force':
          _rejectInline(flag, parsedFlag.inlineValue);
          force = true;
        default:
          throw FormatException(
            flag.startsWith('-')
                ? 'Unknown option: $flag'
                : 'Unexpected positional argument: $raw',
          );
      }
    }

    if (dir == null) {
      throw const FormatException(
        'Missing required option: --dir <dataset-dir>.',
      );
    }

    return BuildAnatomyOptions(
      dir: dir,
      sex: sex,
      rigPrefix: rigPrefix,
      force: force,
    );
  }

  /// Default standing rig prefix used for derived [BodyAnatomy.rig] names.
  static const String defaultRigPrefix = 'body-palm-flat';

  /// Usage text for `build-anatomy --help`.
  static const String usage = '''
Usage: dart run exercise_player_3d:dataset build-anatomy [options]

Options:
  --dir <dataset-dir>         Local dataset directory containing catalog.json and clips/ (required)
  --sex <male|female|both>    Anatomical variants to build (default: both)
  --rig-prefix <prefix>       Target standing rig prefix (default: $defaultRigPrefix)
  --force                     Overwrite existing anatomy/<sex>.{json,bin} files
  -h, --help                  Show this help text and exit
''';

  /// Local dataset directory.
  final String dir;

  /// Sex variant selection.
  final DatasetSex sex;

  /// Standing rig prefix (`<rigPrefix>-<sex>`).
  final String rigPrefix;

  /// Whether to overwrite existing anatomy files.
  final bool force;

  /// Whether `--help` / `-h` was requested.
  final bool showHelp;
}

/// Parsed options for the `upload` subcommand.
class UploadOptions {
  /// Creates [UploadOptions].
  const UploadOptions({
    required this.dir,
    required this.provider,
    required this.bucket,
    required this.prefix,
    required this.cacheControl,
    required this.dryRun,
    this.endpoint,
    this.showHelp = false,
  });

  /// Parses CLI [args] for `upload`.
  ///
  /// Throws [FormatException] on unknown flags or missing/invalid values.
  factory UploadOptions.parse(List<String> args) {
    String? dir;
    UploadProvider? provider;
    String? bucket;
    var prefix = '';
    String? endpoint;
    var cacheControl = defaultAssetCacheControl;
    var dryRun = false;

    for (var i = 0; i < args.length; i++) {
      final raw = args[i];
      if (raw == '--help' || raw == '-h') {
        return const UploadOptions(
          dir: '',
          provider: UploadProvider.s3,
          bucket: '',
          prefix: '',
          cacheControl: defaultAssetCacheControl,
          dryRun: false,
          showHelp: true,
        );
      }

      final parsedFlag = _splitFlag(raw);
      final flag = parsedFlag.flag;
      String takeValue() => _takeFlagValue(args, i, parsedFlag, () => i++);

      switch (flag) {
        case '--dir':
          final value = takeValue().trim();
          if (value.isEmpty) {
            throw const FormatException(
              'Invalid --dir value: directory path must not be empty.',
            );
          }
          dir = value;
        case '--provider':
          provider = _parseEnum(
            takeValue(),
            UploadProvider.values,
            '--provider',
          );
        case '--bucket':
          final value = takeValue().trim();
          if (value.isEmpty || value.contains('://') || value.contains('/')) {
            throw FormatException(
              'Invalid --bucket value "$value": pass a plain bucket name without scheme or path.',
            );
          }
          bucket = value;
        case '--prefix':
          prefix = _normalizePrefix(takeValue());
        case '--endpoint':
          endpoint = _validateHttpUri(takeValue(), '--endpoint').toString();
        case '--cache-control':
          final value = takeValue().trim();
          if (value.isEmpty) {
            throw const FormatException(
              'Invalid --cache-control value: header value must not be empty.',
            );
          }
          cacheControl = value;
        case '--dry-run':
          _rejectInline(flag, parsedFlag.inlineValue);
          dryRun = true;
        default:
          throw FormatException(
            flag.startsWith('-')
                ? 'Unknown option: $flag'
                : 'Unexpected positional argument: $raw',
          );
      }
    }

    if (dir == null) {
      throw const FormatException(
        'Missing required option: --dir <local-data-dir>.',
      );
    }
    if (provider == null) {
      throw const FormatException(
        'Missing required option: --provider <s3|r2|gcs|firebase>.',
      );
    }
    if (bucket == null) {
      throw const FormatException('Missing required option: --bucket <name>.');
    }
    if (provider == UploadProvider.r2 && endpoint == null) {
      throw const FormatException(
        'Missing required option: --endpoint <url> is required for provider r2.',
      );
    }
    if ((provider == UploadProvider.gcs ||
            provider == UploadProvider.firebase) &&
        endpoint != null) {
      throw FormatException(
        '--endpoint is only supported for s3 and r2 providers (got ${provider.key}).',
      );
    }

    return UploadOptions(
      dir: dir,
      provider: provider,
      bucket: bucket,
      prefix: prefix,
      endpoint: endpoint,
      cacheControl: cacheControl,
      dryRun: dryRun,
    );
  }

  /// Default long-lived cache header for immutable binary/mesh/skin assets.
  static const String defaultAssetCacheControl =
      'public, max-age=31536000, immutable';

  /// Short cache header for mutable `catalog.json`.
  static const String catalogCacheControl = 'public, max-age=300';

  /// Usage text for `upload --help`.
  static const String usage = '''
Usage: dart run exercise_player_3d:dataset upload [options]

Options:
  --dir <local-data-dir>             Local dataset directory containing catalog.json (required)
  --provider <s3|r2|gcs|firebase>    Target storage provider (required)
  --bucket <name>                    Destination bucket name (required)
  --prefix <path>                    Optional object key prefix (e.g. exercises)
  --endpoint <url>                   Custom S3-compatible endpoint (required for r2, optional for s3)
  --cache-control <value>            Cache-Control for assets (default: $defaultAssetCacheControl)
  --dry-run                          Preview upload commands with provider dry-run flag
  -h, --help                         Show this help text and exit
''';

  /// Local dataset directory.
  final String dir;

  /// Storage provider.
  final UploadProvider provider;

  /// Target bucket name.
  final String bucket;

  /// Normalized key prefix (empty when uploading to bucket root).
  final String prefix;

  /// Optional S3/R2 endpoint URL.
  final String? endpoint;

  /// Cache-Control header applied to non-catalog assets.
  final String cacheControl;

  /// Whether `--dry-run` is active.
  final bool dryRun;

  /// Whether `--help` / `-h` was requested.
  final bool showHelp;
}

/// Top-level CLI usage text.
const String datasetCliUsage = '''
Usage: dart run exercise_player_3d:dataset <command> [options]

Commands:
  fetch          Download a full or subset TTF1 dataset with resolved dependencies
  build-anatomy  Generate anatomy/<sex>.{json,bin} locally from clips and catalog.json
  upload         Sync a local dataset directory to S3, Cloudflare R2, GCS, or Firebase Storage

Run "dart run exercise_player_3d:dataset <command> --help" for command options.
''';

/// Executes the dataset CLI entrypoint with [args] and returns a process exit code.
///
/// Inject [httpClient], [processRunner], [out], and [err] in unit tests to
/// avoid network requests and external CLI invocations.
Future<int> runDatasetCli(
  List<String> args, {
  http.Client? httpClient,
  ProcessRunner? processRunner,
  StringSink? out,
  StringSink? err,
}) async {
  final outSink = out ?? stdout;
  final errSink = err ?? stderr;

  if (args.isEmpty) {
    errSink
      ..writeln('Error: Missing subcommand.')
      ..writeln()
      ..writeln(datasetCliUsage);
    return 64;
  }

  final command = args.first;
  if (command == '--help' || command == '-h') {
    outSink.writeln(datasetCliUsage);
    return 0;
  }

  final subArgs = args.sublist(1);
  switch (command) {
    case 'fetch':
      final FetchOptions options;
      try {
        options = FetchOptions.parse(subArgs);
      } on FormatException catch (e) {
        errSink
          ..writeln('Error: ${e.message}')
          ..writeln()
          ..writeln(FetchOptions.usage);
        return 64;
      }
      if (options.showHelp) {
        outSink.writeln(FetchOptions.usage);
        return 0;
      }
      final client = httpClient ?? http.Client();
      try {
        return await _runFetch(
          options,
          client: client,
          out: outSink,
          err: errSink,
        );
      } finally {
        if (httpClient == null) {
          client.close();
        }
      }

    case 'build-anatomy':
      final BuildAnatomyOptions options;
      try {
        options = BuildAnatomyOptions.parse(subArgs);
      } on FormatException catch (e) {
        errSink
          ..writeln('Error: ${e.message}')
          ..writeln()
          ..writeln(BuildAnatomyOptions.usage);
        return 64;
      }
      if (options.showHelp) {
        outSink.writeln(BuildAnatomyOptions.usage);
        return 0;
      }
      return _runBuildAnatomy(
        options,
        out: outSink,
        err: errSink,
      );

    case 'upload':
      final UploadOptions options;
      try {
        options = UploadOptions.parse(subArgs);
      } on FormatException catch (e) {
        errSink
          ..writeln('Error: ${e.message}')
          ..writeln()
          ..writeln(UploadOptions.usage);
        return 64;
      }
      if (options.showHelp) {
        outSink.writeln(UploadOptions.usage);
        return 0;
      }
      return _runUpload(
        options,
        processRunner: processRunner ?? Process.run,
        out: outSink,
        err: errSink,
      );

    default:
      errSink
        ..writeln('Error: Unknown subcommand "$command".')
        ..writeln()
        ..writeln(datasetCliUsage);
      return 64;
  }
}

Future<int> _runFetch(
  FetchOptions options, {
  required http.Client client,
  required StringSink out,
  required StringSink err,
}) async {
  final baseUri = Uri.parse(options.baseUrl);
  final outRoot = Directory(options.outDir);

  final Uint8List catalogBytes;
  try {
    catalogBytes = await _httpGetBytes(
      client,
      baseUri.resolve('catalog.json'),
    );
  } on _DatasetCliException catch (e) {
    err.writeln('Error: ${e.message}');
    return 1;
  }

  final List<Map<String, Object?>> catalogEntries;
  try {
    catalogEntries = _parseCatalogEntries(catalogBytes);
  } on FormatException catch (e) {
    err.writeln('Error: Invalid catalog.json: ${e.message}');
    return 1;
  }

  final List<Map<String, Object?>> selectedEntries;
  if (options.fetchAll) {
    selectedEntries = catalogEntries;
  } else {
    final availableIds = <String>{
      for (final entry in catalogEntries) entry['id']! as String,
    };
    final unknownIds = [
      for (final id in options.exerciseIds)
        if (!availableIds.contains(id)) id,
    ];
    if (unknownIds.isNotEmpty) {
      err.writeln(
        'Error: Unknown exercise ID(s): ${unknownIds.join(', ')}.',
      );
      return 1;
    }
    final requested = options.exerciseIds.toSet();
    // Preserve original catalog.json order regardless of --exercises order.
    selectedEntries = [
      for (final entry in catalogEntries)
        if (requested.contains(entry['id'])) entry,
    ];
  }

  final sexes = options.sex.keys;
  final requiredRigs = <String>{};
  final requiredEquipment = <String>{};
  final shouldSynthesizeAnatomy = options.includeAnatomy || options.fetchAll;
  final clipFaceGroupsBySex = <String,
      List<({List<String> muscleNames, List<int> counts, Uint16List faces})>>{};
  var tempCounter = 0;

  Future<Uint8List?> ensureAsset(
    String relativePath, {
    bool readExisting = false,
  }) async {
    final target = _resolveRelativeFile(outRoot, relativePath);
    if (!options.force && target.existsSync()) {
      return readExisting ? target.readAsBytes() : null;
    }
    final bytes = await _httpGetBytes(client, baseUri.resolve(relativePath));
    await _writeAtomically(target, bytes, tempCounter++);
    return bytes;
  }

  Future<bool> tryFetchAssetPair(String jsonRel, String binRel) async {
    final jsonTarget = _resolveRelativeFile(outRoot, jsonRel);
    final binTarget = _resolveRelativeFile(outRoot, binRel);
    if (!options.force && jsonTarget.existsSync() && binTarget.existsSync()) {
      return true;
    }
    final jsonResponse = await _tryHttpGet(client, baseUri.resolve(jsonRel));
    if (jsonResponse == null ||
        jsonResponse.statusCode < 200 ||
        jsonResponse.statusCode >= 300) {
      return false;
    }
    final binResponse = await _tryHttpGet(client, baseUri.resolve(binRel));
    if (binResponse == null ||
        binResponse.statusCode < 200 ||
        binResponse.statusCode >= 300) {
      return false;
    }
    await _writeAtomically(jsonTarget, jsonResponse.bodyBytes, tempCounter++);
    await _writeAtomically(binTarget, binResponse.bodyBytes, tempCounter++);
    return true;
  }

  try {
    // Check remote/local anatomy first so clip face extraction and standing-rig
    // fallback only run for sexes that still need local synthesis.
    final sexesNeedingSynthesis = <String>{};
    for (final sex in sexes) {
      final fetched = await tryFetchAssetPair(
        'anatomy/$sex.json',
        'anatomy/$sex.bin',
      );
      if (!fetched && shouldSynthesizeAnatomy) {
        sexesNeedingSynthesis.add(sex);
      }
    }

    for (final entry in selectedEntries) {
      final id = entry['id']! as String;
      for (final sex in sexes) {
        final clipBytes = (await ensureAsset(
          'clips/$id-$sex.bin',
          readExisting: true,
        ))!;
        final deps = _parseTtf1Dependencies(clipBytes, 'clips/$id-$sex.bin');
        requiredRigs.add(deps.rig);
        requiredEquipment.addAll(deps.equipmentNames);
        if (sexesNeedingSynthesis.contains(sex)) {
          final muscleFaces =
              _parseTtf1MuscleFaces(clipBytes, 'clips/$id-$sex.bin');
          if (muscleFaces.faces.isNotEmpty && muscleFaces.counts.length > 1) {
            clipFaceGroupsBySex.putIfAbsent(sex, () => []).add(
              (
                muscleNames: _extractCatalogMuscleNames(entry),
                counts: muscleFaces.counts,
                faces: muscleFaces.faces,
              ),
            );
          }
        }
      }
    }

    for (final rig in requiredRigs) {
      await ensureAsset('rigs/$rig.json');
      await ensureAsset('rigs/$rig.bin');
    }

    for (final sex in sexesNeedingSynthesis) {
      final standingRig = '${BuildAnatomyOptions.defaultRigPrefix}-$sex';
      if (!requiredRigs.contains(standingRig)) {
        await tryFetchAssetPair(
          'rigs/$standingRig.json',
          'rigs/$standingRig.bin',
        );
      }
    }

    for (final eq in requiredEquipment) {
      await ensureAsset('equipment/$eq.json');
      await ensureAsset('equipment/$eq.bin');
    }

    for (final sex in sexes) {
      await ensureAsset('skins/$sex.jpg');
    }

    for (final sex in sexesNeedingSynthesis) {
      final anatomy = AnatomyParser.deriveFromFaceGroups(
        rig: '${BuildAnatomyOptions.defaultRigPrefix}-$sex',
        clips: clipFaceGroupsBySex[sex] ?? const [],
      );
      final encoded = AnatomyParser.encode(anatomy);
      await _writeAtomically(
        _resolveRelativeFile(outRoot, 'anatomy/$sex.json'),
        Uint8List.fromList(utf8.encode('${encoded.headerJson}\n')),
        tempCounter++,
      );
      await _writeAtomically(
        _resolveRelativeFile(outRoot, 'anatomy/$sex.bin'),
        encoded.binary,
        tempCounter++,
      );
    }

    if (requiredEquipment.any((name) => name.startsWith('gym-'))) {
      await ensureAsset('equipment/gym3d-LICENSE.txt');
    }

    final licenseFile = _resolveRelativeFile(outRoot, 'LICENSE');
    if (options.force || !licenseFile.existsSync()) {
      final licenseUri = baseUri.resolve('../LICENSE');
      final response = await _tryHttpGet(client, licenseUri);
      if (response != null &&
          response.statusCode >= 200 &&
          response.statusCode < 300) {
        await _writeAtomically(
          licenseFile,
          response.bodyBytes,
          tempCounter++,
        );
      }
    }

    final filteredJson =
        '${const JsonEncoder.withIndent('  ').convert(selectedEntries)}\n';
    await _writeAtomically(
      _resolveRelativeFile(outRoot, 'catalog.json'),
      Uint8List.fromList(utf8.encode(filteredJson)),
      tempCounter++,
    );
  } on _DatasetCliException catch (e) {
    err.writeln('Error: ${e.message}');
    return 1;
  } on FormatException catch (e) {
    err.writeln('Error: ${e.message}');
    return 1;
  } on FileSystemException catch (e) {
    err.writeln('Error: ${e.message}');
    return 1;
  }

  out.writeln(
    'Fetched ${selectedEntries.length} exercise(s) '
    '(${sexes.join(', ')}), ${requiredRigs.length} rig(s), '
    '${requiredEquipment.length} equipment asset(s) to ${options.outDir}.',
  );
  return 0;
}

Future<int> _runBuildAnatomy(
  BuildAnatomyOptions options, {
  required StringSink out,
  required StringSink err,
}) async {
  final dir = Directory(options.dir);
  if (!dir.existsSync()) {
    err.writeln('Error: Dataset directory does not exist: ${options.dir}');
    return 1;
  }
  final catalogFile = File(p.join(options.dir, 'catalog.json'));
  if (!catalogFile.existsSync()) {
    err.writeln(
      'Error: Missing catalog.json in ${options.dir}. '
      'Run "fetch" first or point --dir to a valid dataset directory.',
    );
    return 1;
  }

  final List<Map<String, Object?>> catalogEntries;
  try {
    catalogEntries = _parseCatalogEntries(await catalogFile.readAsBytes());
  } on FormatException catch (e) {
    err.writeln('Error: Invalid catalog.json: ${e.message}');
    return 1;
  } on FileSystemException catch (e) {
    err.writeln('Error: ${e.message}');
    return 1;
  }

  var builtCount = 0;
  var skippedCount = 0;
  var tempCounter = 0;

  try {
    for (final sex in options.sex.keys) {
      final jsonTarget = _resolveRelativeFile(dir, 'anatomy/$sex.json');
      final binTarget = _resolveRelativeFile(dir, 'anatomy/$sex.bin');
      if (!options.force && jsonTarget.existsSync() && binTarget.existsSync()) {
        out.writeln(
          'Skipped anatomy/$sex.{json,bin} '
          '(already exists; pass --force to overwrite).',
        );
        skippedCount++;
        continue;
      }

      final clipGroups = <({
        List<String> muscleNames,
        List<int> counts,
        Uint16List faces,
      })>[];

      for (final entry in catalogEntries) {
        final id = entry['id']! as String;
        final relClip = 'clips/$id-$sex.bin';
        final clipFile = _resolveRelativeFile(dir, relClip);
        if (!clipFile.existsSync()) {
          continue;
        }
        final clipBytes = await clipFile.readAsBytes();
        final muscleFaces = _parseTtf1MuscleFaces(clipBytes, relClip);
        clipGroups.add(
          (
            muscleNames: _extractCatalogMuscleNames(entry),
            counts: muscleFaces.counts,
            faces: muscleFaces.faces,
          ),
        );
      }

      if (clipGroups.isEmpty) {
        if (options.sex != DatasetSex.both) {
          err.writeln(
            'Error: No clips found for sex "$sex" in ${p.join(options.dir, 'clips')}.',
          );
          return 1;
        }
        out.writeln(
          'No clips found for $sex; skipping anatomy/$sex.{json,bin}.',
        );
        continue;
      }

      final anatomy = AnatomyParser.deriveFromFaceGroups(
        rig: '${options.rigPrefix}-$sex',
        clips: clipGroups,
      );
      final encoded = AnatomyParser.encode(anatomy);
      await _writeAtomically(
        jsonTarget,
        Uint8List.fromList(utf8.encode('${encoded.headerJson}\n')),
        tempCounter++,
      );
      await _writeAtomically(binTarget, encoded.binary, tempCounter++);
      builtCount++;

      out.writeln(
        'Built anatomy/$sex.{json,bin}: ${anatomy.muscles.length} muscle(s), '
        '${anatomy.faces.length} triangle entry(s), rig: ${anatomy.rig} '
        '(from ${clipGroups.length} clip(s)).',
      );
    }
  } on FormatException catch (e) {
    err.writeln('Error: ${e.message}');
    return 1;
  } on FileSystemException catch (e) {
    err.writeln('Error: ${e.message}');
    return 1;
  }

  if (builtCount == 0 && skippedCount == 0) {
    err.writeln(
      'Error: No clips found in ${p.join(options.dir, 'clips')}.',
    );
    return 1;
  }

  return 0;
}

Future<int> _runUpload(
  UploadOptions options, {
  required ProcessRunner processRunner,
  required StringSink out,
  required StringSink err,
}) async {
  final dir = Directory(options.dir);
  if (!dir.existsSync()) {
    err.writeln('Error: Dataset directory does not exist: ${options.dir}');
    return 1;
  }
  final catalogPath = p.join(options.dir, 'catalog.json');
  if (!File(catalogPath).existsSync()) {
    err.writeln(
      'Error: Missing catalog.json in ${options.dir}. '
      'Run "fetch" first or point --dir to a valid dataset directory.',
    );
    return 1;
  }

  final commands = _buildUploadCommands(options, catalogPath);
  for (final cmd in commands) {
    final prefixLabel = options.dryRun ? '[dry-run] ' : '';
    out.writeln('$prefixLabel${cmd.executable} ${cmd.arguments.join(' ')}');

    final ProcessResult result;
    try {
      result = await processRunner(cmd.executable, cmd.arguments);
    } on ProcessException catch (e) {
      err.writeln(_missingBinaryMessage(cmd.executable, e));
      return 127;
    }

    final stdoutText = '${result.stdout}'.trimRight();
    if (stdoutText.isNotEmpty) {
      out.writeln(stdoutText);
    }
    final stderrText = '${result.stderr}'.trimRight();
    if (stderrText.isNotEmpty) {
      err.writeln(stderrText);
    }
    if (result.exitCode != 0) {
      return result.exitCode;
    }
  }
  return 0;
}

List<({String executable, List<String> arguments})> _buildUploadCommands(
  UploadOptions options,
  String catalogPath,
) {
  final scheme = switch (options.provider) {
    UploadProvider.s3 || UploadProvider.r2 => 's3',
    UploadProvider.gcs || UploadProvider.firebase => 'gs',
  };
  final destBase = options.prefix.isEmpty
      ? '$scheme://${options.bucket}'
      : '$scheme://${options.bucket}/${options.prefix}';
  final destCatalog = '$destBase/catalog.json';

  switch (options.provider) {
    case UploadProvider.s3:
    case UploadProvider.r2:
      final endpointArgs = options.endpoint == null
          ? const <String>[]
          : <String>['--endpoint-url', options.endpoint!];
      final dryRunArgs = options.dryRun ? const ['--dryrun'] : const <String>[];
      return [
        (
          executable: 'aws',
          arguments: <String>[
            's3',
            'sync',
            options.dir,
            destBase,
            '--exclude',
            'catalog.json',
            '--cache-control',
            options.cacheControl,
            ...endpointArgs,
            ...dryRunArgs,
          ],
        ),
        (
          executable: 'aws',
          arguments: <String>[
            's3',
            'cp',
            catalogPath,
            destCatalog,
            '--cache-control',
            UploadOptions.catalogCacheControl,
            '--content-type',
            'application/json',
            ...endpointArgs,
            ...dryRunArgs,
          ],
        ),
      ];

    case UploadProvider.gcs:
    case UploadProvider.firebase:
      final dryRunArgs =
          options.dryRun ? const ['--dry-run'] : const <String>[];
      return [
        (
          executable: 'gcloud',
          arguments: <String>[
            'storage',
            'rsync',
            '-r',
            r'--exclude=^catalog\.json$',
            '--cache-control=${options.cacheControl}',
            ...dryRunArgs,
            options.dir,
            destBase,
          ],
        ),
        (
          executable: 'gcloud',
          arguments: <String>[
            'storage',
            'cp',
            '--cache-control=${UploadOptions.catalogCacheControl}',
            '--content-type=application/json',
            ...dryRunArgs,
            catalogPath,
            destCatalog,
          ],
        ),
      ];
  }
}

String _missingBinaryMessage(String executable, ProcessException error) {
  final installHint = switch (executable) {
    'aws' =>
      'Install AWS CLI v2: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html',
    'gcloud' =>
      'Install Google Cloud CLI: https://cloud.google.com/sdk/docs/install',
    _ => 'Ensure "$executable" is installed and on your PATH.',
  };
  return 'Error: Required CLI "$executable" was not found (${error.message}). $installHint';
}

({Map<String, Object?> header, int payloadOffset}) _parseTtf1Header(
  Uint8List bytes,
  String label,
) {
  if (bytes.lengthInBytes < 16 ||
      bytes[0] != 0x54 ||
      bytes[1] != 0x54 ||
      bytes[2] != 0x46 ||
      bytes[3] != 0x31) {
    throw FormatException('Invalid TTF1 magic bytes in $label');
  }
  final payloadOffset =
      ByteData.sublistView(bytes, 4, 8).getUint32(0, Endian.little);
  if (payloadOffset < 16 ||
      payloadOffset % 16 != 0 ||
      payloadOffset > bytes.lengthInBytes) {
    throw FormatException(
      'Invalid TTF1 payload offset $payloadOffset in $label',
    );
  }
  final headerJson =
      utf8.decode(Uint8List.sublistView(bytes, 8, payloadOffset)).trim();
  final decoded = jsonDecode(headerJson);
  if (decoded is! Map<String, Object?>) {
    throw FormatException('TTF1 header in $label must be a JSON object');
  }
  return (header: decoded, payloadOffset: payloadOffset);
}

({String rig, Set<String> equipmentNames}) _parseTtf1Dependencies(
  Uint8List bytes,
  String label,
) {
  final decoded = _parseTtf1Header(bytes, label).header;
  final rig = decoded['rig'];
  if (rig is! String || rig.isEmpty) {
    throw FormatException('TTF1 header in $label missing required rig name');
  }
  _validateSafeId(rig, 'rig name in $label');

  final equipment = <String>{};
  void addNonEmpty(Object? value) {
    if (value is String && value.isNotEmpty) {
      equipment.add(_validateSafeId(value, 'equipment name in $label'));
    }
  }

  addNonEmpty(decoded['prop']);
  addNonEmpty(decoded['stationary']);
  final pieces = decoded['pieces'];
  if (pieces is List<Object?>) {
    for (final piece in pieces) {
      if (piece is List<Object?> && piece.isNotEmpty) {
        addNonEmpty(piece[0]);
      }
    }
  }
  final rigid = decoded['rigid'];
  if (rigid is List<Object?>) {
    for (final item in rigid) {
      addNonEmpty(item);
    }
  }

  return (rig: rig, equipmentNames: equipment);
}

({List<int> counts, Uint16List faces}) _parseTtf1MuscleFaces(
  Uint8List bytes,
  String label,
) {
  final (:header, :payloadOffset) = _parseTtf1Header(bytes, label);
  final rawLayout = header['layout'];
  if (rawLayout is! Map<String, Object?>) {
    throw FormatException('TTF1 header in $label missing "layout" map');
  }
  final rawFaces = rawLayout['faces'];
  if (rawFaces == null) {
    return (counts: const <int>[], faces: Uint16List(0));
  }
  final rawCounts = header['counts'];
  if (rawCounts is! List<Object?>) {
    throw FormatException(
      'TTF1 header in $label missing integer list "counts"',
    );
  }
  final counts = <int>[];
  for (final item in rawCounts) {
    if (item is! int || item < 0) {
      throw FormatException(
        'Invalid "counts" entry in TTF1 header of $label: expected non-negative integer',
      );
    }
    counts.add(item);
  }
  if (rawFaces is! List<Object?> || rawFaces.length < 2) {
    throw FormatException('Invalid "layout.faces" slice in $label');
  }
  final offset = rawFaces[0];
  final byteLength = rawFaces[1];
  if (offset is! int || byteLength is! int || offset < 0 || byteLength < 0) {
    throw FormatException(
      'Invalid "layout.faces" bounds in $label: must be non-negative integers',
    );
  }
  if (byteLength.isOdd) {
    throw FormatException(
      'Invalid "layout.faces" byteLength ($byteLength) in $label: must be even',
    );
  }
  final payloadLength = bytes.lengthInBytes - payloadOffset;
  if (offset > payloadLength || byteLength > payloadLength - offset) {
    throw FormatException(
      'TTF1 "layout.faces" [$offset, $byteLength] exceeds payload length ($payloadLength) in $label',
    );
  }

  final count = byteLength ~/ 2;
  if (count == 0) {
    return (counts: counts, faces: Uint16List(0));
  }
  // Copy just the faces slice so the full raw clip buffer can be GC'd immediately.
  final absoluteOffset = payloadOffset + offset;
  final data = ByteData.sublistView(
    bytes,
    absoluteOffset,
    absoluteOffset + byteLength,
  );
  final faces = Uint16List(count);
  for (var i = 0; i < count; i++) {
    faces[i] = data.getUint16(i * 2, Endian.little);
  }
  return (counts: counts, faces: faces);
}

List<String> _extractCatalogMuscleNames(Map<String, Object?> entry) {
  final rawMuscles = entry['muscles'];
  if (rawMuscles == null) {
    return const <String>[];
  }
  if (rawMuscles is! List<Object?>) {
    throw FormatException(
      'Catalog entry "${entry['id']}" has non-list "muscles" field',
    );
  }
  final names = <String>[];
  for (final item in rawMuscles) {
    if (item is! Map<String, Object?> || item['name'] is! String) {
      throw FormatException(
        'Catalog entry "${entry['id']}" has invalid muscle entry',
      );
    }
    names.add(item['name']! as String);
  }
  return names;
}

List<Map<String, Object?>> _parseCatalogEntries(Uint8List bytes) {
  final decoded = jsonDecode(utf8.decode(bytes));
  if (decoded is! List<Object?>) {
    throw const FormatException('Catalog JSON must be a top-level array');
  }
  final entries = <Map<String, Object?>>[];
  for (final item in decoded) {
    if (item is! Map<String, Object?>) {
      throw const FormatException('Catalog entry must be a JSON object');
    }
    final id = item['id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('Catalog entry missing string "id"');
    }
    _validateSafeId(id, 'catalog exercise ID');
    entries.add(item);
  }
  return entries;
}

Future<Uint8List> _httpGetBytes(http.Client client, Uri uri) async {
  final http.Response response;
  try {
    response = await client.get(uri);
  } on Object catch (e) {
    throw _DatasetCliException('Network error fetching $uri: $e');
  }
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw _DatasetCliException('HTTP ${response.statusCode} fetching $uri');
  }
  return response.bodyBytes;
}

Future<http.Response?> _tryHttpGet(http.Client client, Uri uri) async {
  try {
    return await client.get(uri);
  } on Object {
    return null;
  }
}

final _safeIdPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

String _validateSafeId(String value, String label) {
  if (value.isEmpty ||
      value.contains('..') ||
      !_safeIdPattern.hasMatch(value)) {
    throw FormatException(
      'Invalid $label "$value": must be a single safe identifier segment.',
    );
  }
  return value;
}

File _resolveRelativeFile(Directory root, String relativePath) {
  final joined = p.joinAll([root.path, ...relativePath.split('/')]);
  final rootAbs = p.normalize(p.absolute(root.path));
  final targetAbs = p.normalize(p.absolute(joined));
  if (!p.isWithin(rootAbs, targetAbs)) {
    throw FormatException(
      'Refusing to resolve path outside output directory: "$relativePath".',
    );
  }
  return File(targetAbs);
}

Future<void> _writeAtomically(
  File target,
  Uint8List bytes,
  int tempCounter,
) async {
  final parent = target.parent;
  if (!parent.existsSync()) {
    await parent.create(recursive: true);
  }
  final tmp = File(
    '${target.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}.$tempCounter',
  );
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
  } on Object {
    if (tmp.existsSync()) {
      await tmp.delete();
    }
    rethrow;
  }
}

Uri _normalizeBaseUri(Uri uri) =>
    uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');

String _normalizePrefix(String raw) {
  final segments =
      raw.trim().split('/').where((segment) => segment.isNotEmpty).toList();
  for (final segment in segments) {
    if (segment == '.' || segment == '..') {
      throw FormatException(
        'Invalid --prefix value "$raw": path traversal segments are not allowed.',
      );
    }
  }
  return segments.join('/');
}

({String flag, String? inlineValue}) _splitFlag(String raw) {
  final eqIdx = raw.indexOf('=');
  if (raw.startsWith('--') && eqIdx > 2) {
    return (
      flag: raw.substring(0, eqIdx),
      inlineValue: raw.substring(eqIdx + 1),
    );
  }
  return (flag: raw, inlineValue: null);
}

String _takeFlagValue(
  List<String> args,
  int index,
  ({String flag, String? inlineValue}) parsedFlag,
  void Function() advance,
) {
  if (parsedFlag.inlineValue != null) {
    return parsedFlag.inlineValue!;
  }
  if (index + 1 >= args.length) {
    throw FormatException('Missing value for ${parsedFlag.flag}.');
  }
  advance();
  return args[index + 1];
}

void _rejectInline(String flag, String? inlineValue) {
  if (inlineValue != null) {
    throw FormatException('$flag does not accept a value.');
  }
}

Uri _validateHttpUri(String raw, String flag) {
  final value = raw.trim();
  final uri = Uri.tryParse(value);
  final valid = uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
  if (!valid) {
    throw FormatException(
      'Invalid $flag value "$value": must be an absolute http or https URL.',
    );
  }
  return uri;
}

T _parseEnum<T extends Enum>(String raw, List<T> values, String flag) {
  final normalized = raw.trim().toLowerCase();
  for (final value in values) {
    if (value.name.toLowerCase() == normalized) {
      return value;
    }
  }
  final allowed = values.map((v) => v.name).join('|');
  throw FormatException(
    'Invalid $flag value "$raw": expected one of $allowed.',
  );
}

class _DatasetCliException implements Exception {
  const _DatasetCliException(this.message);

  final String message;
}
