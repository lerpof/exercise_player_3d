/// Selection strategy for choosing which exercises to evaluate.
enum EvalSelectionMode {
  /// Sweep every exercise in the dataset catalog.
  all,

  /// Sweep one representative exercise per unique `ClipHeader.rig` name.
  rigSample,

  /// Sweep only explicitly specified exercise IDs.
  exercise,
}

/// Anatomical sex filter for clip evaluation.
enum EvalSexFilter {
  /// Evaluate only male clips.
  male,

  /// Evaluate only female clips.
  female,

  /// Evaluate both male and female clips.
  both,
}

/// Animation mode filter for validation.
enum EvalModesFilter {
  /// Validate only the `'good'` form mode.
  good,

  /// Validate `'good'` and all mistake modes present in each clip.
  all,
}

/// PNG contact-sheet rendering policy.
enum EvalRenderMode {
  /// Render PNG contact sheets only for modes with detected anomalies.
  failed,

  /// Render PNG contact sheets for every evaluated mode.
  all,

  /// Skip PNG contact-sheet rendering.
  none,
}

/// Parsed CLI configuration for the headless animation evaluation runner.
///
/// Kept pure Dart (no Flutter or package imports) so `tool/eval.dart` can parse
/// flags and print `--help` without starting the Flutter engine.
class EvalConfig {
  /// Creates an [EvalConfig].
  const EvalConfig({
    this.selectionMode = EvalSelectionMode.all,
    this.exerciseIds = const <String>[],
    this.sexFilter = EvalSexFilter.both,
    this.modesFilter = EvalModesFilter.all,
    this.renderMode = EvalRenderMode.failed,
    this.baseUrl = defaultBaseUrl,
    this.cacheDir = defaultCacheDir,
    this.outDir = defaultOutDir,
    this.frameStride = 1,
    this.failOnWarning = false,
    this.checkOcclusion = true,
    this.showHelp = false,
  }) : assert(frameStride >= 1, 'frameStride must be >= 1');

  /// Restores an [EvalConfig] from a JSON map produced by [toJson].
  factory EvalConfig.fromJson(Map<String, Object?> json) {
    final rawIds = json['exerciseIds'] as List<Object?>? ?? const <Object?>[];
    final frameStride = (json['frameStride'] as num?)?.toInt() ?? 1;
    if (frameStride < 1) {
      throw ArgumentError.value(frameStride, 'frameStride', 'must be >= 1');
    }
    return EvalConfig(
      selectionMode: EvalSelectionMode.values.byName(
        json['selectionMode']! as String,
      ),
      exerciseIds: List<String>.unmodifiable([
        for (final id in rawIds) id! as String,
      ]),
      sexFilter: EvalSexFilter.values.byName(
        json['sexFilter'] as String? ?? EvalSexFilter.both.name,
      ),
      modesFilter: EvalModesFilter.values.byName(
        json['modesFilter'] as String? ?? EvalModesFilter.all.name,
      ),
      renderMode: EvalRenderMode.values.byName(
        json['renderMode'] as String? ?? EvalRenderMode.failed.name,
      ),
      baseUrl: json['baseUrl'] as String? ?? defaultBaseUrl,
      cacheDir: json['cacheDir'] as String? ?? defaultCacheDir,
      outDir: json['outDir'] as String? ?? defaultOutDir,
      frameStride: frameStride,
      failOnWarning: json['failOnWarning'] as bool? ?? false,
      checkOcclusion: json['checkOcclusion'] as bool? ?? true,
    );
  }

  /// Parses CLI [args] into an [EvalConfig].
  ///
  /// Throws [FormatException] on unknown flags, missing/invalid values,
  /// conflicting selection flags, or when none of `--all`, `--rig-sample`, or
  /// `--exercise` is supplied (unless `--help` / `-h` is present).
  factory EvalConfig.parse(List<String> args) {
    EvalSelectionMode? selectionMode;
    final exerciseIds = <String>{};
    var sexFilter = EvalSexFilter.both;
    var modesFilter = EvalModesFilter.all;
    var renderMode = EvalRenderMode.failed;
    var baseUrl = defaultBaseUrl;
    var cacheDir = defaultCacheDir;
    var outDir = defaultOutDir;
    var frameStride = 1;
    var failOnWarning = false;
    var checkOcclusion = true;

    void setSelection(EvalSelectionMode mode, String flag) {
      if (selectionMode != null && selectionMode != mode) {
        throw FormatException(
          'Conflicting selection flag $flag; choose only one of '
          '--all, --rig-sample, or --exercise.',
        );
      }
      selectionMode = mode;
    }

    for (var i = 0; i < args.length; i++) {
      final raw = args[i];
      if (raw == '--help' || raw == '-h') {
        return const EvalConfig(showHelp: true);
      }

      String flag;
      String? inlineValue;
      final eqIdx = raw.indexOf('=');
      if (raw.startsWith('--') && eqIdx > 2) {
        flag = raw.substring(0, eqIdx);
        inlineValue = raw.substring(eqIdx + 1);
      } else {
        flag = raw;
      }

      String takeValue() {
        if (inlineValue != null) {
          return inlineValue;
        }
        if (i + 1 >= args.length) {
          throw FormatException('Missing value for $flag.');
        }
        return args[++i];
      }

      void rejectInline() {
        if (inlineValue != null) {
          throw FormatException('$flag does not accept a value.');
        }
      }

      switch (flag) {
        case '--all':
          rejectInline();
          setSelection(EvalSelectionMode.all, flag);
        case '--rig-sample':
          rejectInline();
          setSelection(EvalSelectionMode.rigSample, flag);
        case '--exercise':
          setSelection(EvalSelectionMode.exercise, flag);
          final value = takeValue();
          final parts = value.split(',');
          for (final part in parts) {
            final trimmed = part.trim();
            if (trimmed.isEmpty) {
              throw FormatException(
                'Invalid --exercise value "$value": exercise ID must not be empty.',
              );
            }
            exerciseIds.add(trimmed);
          }
        case '--sex':
          sexFilter = _parseEnum(
            takeValue(),
            EvalSexFilter.values,
            '--sex',
          );
        case '--modes':
          modesFilter = _parseEnum(
            takeValue(),
            EvalModesFilter.values,
            '--modes',
          );
        case '--render':
          renderMode = _parseEnum(
            takeValue(),
            EvalRenderMode.values,
            '--render',
          );
        case '--base-url':
          final value = takeValue().trim();
          final uri = Uri.tryParse(value);
          final validHttp = uri != null &&
              (uri.scheme == 'http' || uri.scheme == 'https') &&
              uri.host.isNotEmpty;
          final validFile = uri != null && uri.scheme == 'file';
          if (!validHttp && !validFile) {
            throw FormatException(
              'Invalid --base-url value "$value": must be an absolute http, https, or file URI.',
            );
          }
          baseUrl = value;
        case '--cache-dir':
          final value = takeValue().trim();
          if (value.isEmpty) {
            throw const FormatException(
              'Invalid --cache-dir value: directory path must not be empty.',
            );
          }
          cacheDir = value;
        case '--out-dir':
          final value = takeValue().trim();
          if (value.isEmpty) {
            throw const FormatException(
              'Invalid --out-dir value: directory path must not be empty.',
            );
          }
          outDir = value;
        case '--frame-stride':
          final value = takeValue().trim();
          final parsed = int.tryParse(value);
          if (parsed == null || parsed < 1) {
            throw FormatException(
              'Invalid --frame-stride value "$value": must be an integer >= 1.',
            );
          }
          frameStride = parsed;
        case '--fail-on-warning':
          rejectInline();
          failOnWarning = true;
        case '--no-occlusion':
          rejectInline();
          checkOcclusion = false;
        default:
          throw FormatException(
            flag.startsWith('-')
                ? 'Unknown option: $flag'
                : 'Unexpected positional argument: $raw',
          );
      }
    }

    if (selectionMode == null) {
      throw const FormatException(
        'Must specify one of --all, --rig-sample, or --exercise.',
      );
    }

    return EvalConfig(
      selectionMode: selectionMode!,
      exerciseIds: List<String>.unmodifiable(exerciseIds),
      sexFilter: sexFilter,
      modesFilter: modesFilter,
      renderMode: renderMode,
      baseUrl: baseUrl,
      cacheDir: cacheDir,
      outDir: outDir,
      frameStride: frameStride,
      failOnWarning: failOnWarning,
      checkOcclusion: checkOcclusion,
    );
  }

  /// Default TalkToFit 3D dataset base URI.
  static const String defaultBaseUrl =
      'https://raw.githubusercontent.com/cihataykas/talktofit-3d-exercises/main/data/';

  /// Default local disk cache directory for downloaded `TTF1` assets.
  static const String defaultCacheDir = 'data';

  /// Default output directory for reports and contact-sheet PNGs.
  static const String defaultOutDir = 'build/eval';

  /// CLI usage text printed by `--help` / `-h` and argument errors.
  static const String usage = '''
Usage: fvm dart run tool/eval.dart [selection] [options]

Selection (required unless --help is passed):
  --all                    Sweep every exercise in catalog.json
  --rig-sample             Sweep 1 representative exercise per unique ClipHeader.rig
  --exercise <id[,id...]>  Sweep specific exercise ID(s) (repeatable or comma-separated)

Options:
  --sex <male|female|both>     Sex variants to evaluate (default: both)
  --modes <good|all>           Validate only 'good' or all modes (default: all)
  --render <failed|all|none>   Contact-sheet PNG rendering policy (default: failed)
  --base-url <uri>             Dataset base URI (default: $defaultBaseUrl)
  --cache-dir <path>           Local asset cache directory (default: data/)
  --out-dir <path>             Report and PNG output directory (default: build/eval/)
  --frame-stride <n>           Evaluate every n-th frame, >= 1 (default: 1)
  --fail-on-warning            Exit 1 when warnings are found without errors
  --no-occlusion               Skip software Z-buffer occlusion checks (geometry only)
  -h, --help                   Show this help text and exit

Examples:
  fvm dart run tool/eval.dart --exercise barbell-bench-press --sex female --render all
  fvm dart run tool/eval.dart --rig-sample --render failed
  fvm dart run tool/eval.dart --all --frame-stride 2 --fail-on-warning
''';

  /// Which subset of exercises to sweep.
  final EvalSelectionMode selectionMode;

  /// Explicit exercise IDs when [selectionMode] is [EvalSelectionMode.exercise].
  final List<String> exerciseIds;

  /// Sex variants included in the sweep.
  final EvalSexFilter sexFilter;

  /// Form/mistake modes included in validation.
  final EvalModesFilter modesFilter;

  /// Which evaluated modes produce PNG contact sheets.
  final EvalRenderMode renderMode;

  /// Remote dataset base URI passed to `RemoteExerciseDataSource.baseUrl`.
  final String baseUrl;

  /// Local disk cache directory passed to `RemoteExerciseDataSource`.
  final String cacheDir;

  /// Output directory for `report.json`, `report.md`, and `sheets/`.
  final String outDir;

  /// Frame step used by `AnimationValidator.validate`.
  final int frameStride;

  /// Whether warning-only clips cause a non-zero exit code.
  final bool failOnWarning;

  /// Whether software Z-buffer occlusion checks run after geometry validation.
  final bool checkOcclusion;

  /// Whether `--help` / `-h` was requested.
  final bool showHelp;

  /// Serializes this configuration to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'selectionMode': selectionMode.name,
        'exerciseIds': exerciseIds,
        'sexFilter': sexFilter.name,
        'modesFilter': modesFilter.name,
        'renderMode': renderMode.name,
        'baseUrl': baseUrl,
        'cacheDir': cacheDir,
        'outDir': outDir,
        'frameStride': frameStride,
        'failOnWarning': failOnWarning,
        'checkOcclusion': checkOcclusion,
      };

  static T _parseEnum<T extends Enum>(
    String raw,
    List<T> values,
    String flag,
  ) {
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
}
