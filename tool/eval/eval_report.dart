import 'dart:convert';

import 'animation_validator.dart';

/// Per-rig rollup of Layer 1 validation outcomes.
class RigAuditSummary {
  /// Creates a [RigAuditSummary].
  const RigAuditSummary({
    required this.rigName,
    required this.totalClips,
    required this.passedClips,
    required this.warningClips,
    required this.errorClips,
    required this.loadErrors,
  });

  /// Restores a [RigAuditSummary] from a JSON map.
  factory RigAuditSummary.fromJson(Map<String, Object?> json) {
    return RigAuditSummary(
      rigName: json['rigName']! as String,
      totalClips: (json['totalClips']! as num).toInt(),
      passedClips: (json['passedClips']! as num).toInt(),
      warningClips: (json['warningClips']! as num).toInt(),
      errorClips: (json['errorClips']! as num).toInt(),
      loadErrors: (json['loadErrors']! as num).toInt(),
    );
  }

  /// Shared body rig name.
  final String rigName;

  /// Total clips audited on this rig.
  final int totalClips;

  /// Clips on this rig with zero anomalies and no load error.
  final int passedClips;

  /// Clips on this rig whose worst severity is `warning`.
  final int warningClips;

  /// Clips on this rig whose worst severity is `error` (excluding [loadErrors]).
  final int errorClips;

  /// Clips on this rig that failed to load or parse.
  final int loadErrors;

  /// Serializes this rig summary to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'rigName': rigName,
        'totalClips': totalClips,
        'passedClips': passedClips,
        'warningClips': warningClips,
        'errorClips': errorClips,
        'loadErrors': loadErrors,
      };
}

/// Structured Layer 1 evaluation report (`report.json` and `report.md`).
class EvalReport {
  /// Creates an [EvalReport], sorting [results] with errors first (ranking
  /// `nonFinite` above finite anomalies and normalized ratios descending),
  /// then warnings, then passes.
  EvalReport({
    required List<ClipAuditResult> results,
    DateTime? generatedAt,
    this.thresholds = const ValidationThresholds(),
  })  : generatedAt = (generatedAt ?? DateTime.now()).toUtc(),
        results = List<ClipAuditResult>.unmodifiable(
          List<ClipAuditResult>.of(results)..sort(_compareResults),
        ) {
    var passed = 0;
    var warnings = 0;
    var errors = 0;
    var loads = 0;
    final perRig = <String, _MutableRigCounts>{};

    for (final r in this.results) {
      final rigBucket = perRig.putIfAbsent(r.rigName, _MutableRigCounts.new);
      rigBucket.total++;
      if (r.loadError != null) {
        loads++;
        rigBucket.loadErrors++;
      } else if (r.worstSeverity == AnomalySeverity.error) {
        errors++;
        rigBucket.errors++;
      } else if (r.worstSeverity == AnomalySeverity.warning) {
        warnings++;
        rigBucket.warnings++;
      } else {
        passed++;
        rigBucket.passed++;
      }
    }

    totalClips = this.results.length;
    passedClips = passed;
    warningClips = warnings;
    errorClips = errors;
    loadErrors = loads;

    final sortedRigNames = perRig.keys.toList()..sort();
    rigBreakdown = Map<String, RigAuditSummary>.unmodifiable({
      for (final rig in sortedRigNames)
        rig: RigAuditSummary(
          rigName: rig,
          totalClips: perRig[rig]!.total,
          passedClips: perRig[rig]!.passed,
          warningClips: perRig[rig]!.warnings,
          errorClips: perRig[rig]!.errors,
          loadErrors: perRig[rig]!.loadErrors,
        ),
    });
  }

  /// Restores an [EvalReport] from a JSON map.
  factory EvalReport.fromJson(Map<String, Object?> json) {
    final rawResults = json['results'] as List<Object?>? ?? const [];
    final rawThresholds = json['thresholds'] as Map<String, Object?>?;
    return EvalReport(
      generatedAt: json['generatedAt'] != null
          ? DateTime.parse(json['generatedAt']! as String)
          : null,
      thresholds: rawThresholds != null
          ? ValidationThresholds.fromJson(rawThresholds)
          : const ValidationThresholds(),
      results: [
        for (final item in rawResults)
          ClipAuditResult.fromJson(item! as Map<String, Object?>),
      ],
    );
  }

  /// UTC timestamp when the report was generated.
  final DateTime generatedAt;

  /// Threshold configuration used for this run.
  final ValidationThresholds thresholds;

  /// Sorted clip results (errors first, `nonFinite` above finite, normalized
  /// ratio descending).
  final List<ClipAuditResult> results;

  /// Total clips included in this report.
  late final int totalClips;

  /// Clips that passed with zero anomalies and no load error.
  late final int passedClips;

  /// Clips whose worst severity is `warning`.
  late final int warningClips;

  /// Clips whose worst severity is `error` (excluding [loadErrors]).
  late final int errorClips;

  /// Clips that failed to load or parse before validation.
  late final int loadErrors;

  /// Per-rig summary rollup keyed by rig name.
  late final Map<String, RigAuditSummary> rigBreakdown;

  /// Serializes this report to a JSON-encodable map (`report.json`).
  Map<String, Object?> toJson() => <String, Object?>{
        'generatedAt': generatedAt.toIso8601String(),
        'summary': <String, Object?>{
          'totalClips': totalClips,
          'passedClips': passedClips,
          'warningClips': warningClips,
          'errorClips': errorClips,
          'loadErrors': loadErrors,
        },
        'thresholds': thresholds.toJson(),
        'rigBreakdown': {
          for (final entry in rigBreakdown.entries)
            entry.key: entry.value.toJson(),
        },
        'results': [for (final r in results) r.toJson()],
      };

  /// Formats [toJson] as indented JSON for `report.json`.
  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats a human- and PR-friendly Markdown summary (`report.md`).
  String toMarkdown({int topLimit = 50}) {
    final buf = StringBuffer()
      ..writeln('# Animation Self-Evaluation Report')
      ..writeln()
      ..writeln('Generated: `${generatedAt.toIso8601String()}`')
      ..writeln()
      ..writeln('## Summary')
      ..writeln()
      ..writeln('| Metric | Count |')
      ..writeln('| --- | ---: |')
      ..writeln('| Total Clips | $totalClips |')
      ..writeln('| Passed | $passedClips |')
      ..writeln('| Warnings | $warningClips |')
      ..writeln('| Errors | $errorClips |')
      ..writeln('| Load Errors | $loadErrors |')
      ..writeln();

    if (rigBreakdown.isNotEmpty) {
      buf
        ..writeln('## Per-Rig Rollup')
        ..writeln()
        ..writeln('| Rig | Total | Passed | Warnings | Errors | Load Errors |')
        ..writeln('| --- | ---: | ---: | ---: | ---: | ---: |');
      for (final rig in rigBreakdown.values) {
        buf.writeln(
          '| `${rig.rigName}` | ${rig.totalClips} | ${rig.passedClips} | '
          '${rig.warningClips} | ${rig.errorClips} | ${rig.loadErrors} |',
        );
      }
      buf.writeln();
    }

    final flagged = results.where((r) => !r.passed).toList();
    buf
      ..writeln('## Top Anomalies')
      ..writeln();
    if (flagged.isEmpty) {
      buf.writeln('All $totalClips clips passed with zero anomalies.');
      return buf.toString();
    }

    buf
      ..writeln(
        '| Exercise | Sex | Rig | Severity | Kind | Mode | Frame | View | Metric | Threshold | Affected | Detail |',
      )
      ..writeln(
        '| --- | --- | --- | --- | --- | --- | ---: | --- | ---: | ---: | ---: | --- |',
      );

    final shown = flagged.take(topLimit);
    for (final r in shown) {
      if (r.loadError != null) {
        buf.writeln(
          '| `${r.exerciseId}` | ${r.sex} | `${r.rigName}` | error | '
          'loadError | - | - | - | - | - | - | ${_escapeCell(r.loadError!)} |',
        );
        continue;
      }
      final top = r.anomalies.first;
      final viewCell =
          top.viewpoint != null ? _escapeCell(top.viewpoint!) : '-';
      buf.writeln(
        '| `${r.exerciseId}` | ${r.sex} | `${r.rigName}` | '
        '${top.severity.name} | ${top.kind.name} | `${top.mode}` | '
        '${top.frame} | $viewCell | ${top.metric.toStringAsFixed(3)} | '
        '${top.threshold.toStringAsFixed(3)} | ${top.affectedCount} | '
        '${_escapeCell(top.detail)} |',
      );
    }

    if (flagged.length > topLimit) {
      buf
        ..writeln()
        ..writeln(
          '_Showing $topLimit of ${flagged.length} flagged clips._',
        );
    }

    return buf.toString();
  }

  static String _escapeCell(String text) =>
      text.replaceAll('|', r'\|').replaceAll('\n', ' ');

  static int _compareResults(ClipAuditResult a, ClipAuditResult b) {
    final rankA = _statusRank(a);
    final rankB = _statusRank(b);
    if (rankA != rankB) {
      return rankA.compareTo(rankB);
    }
    final worstA = a.worstAnomaly;
    final worstB = b.worstAnomaly;
    if (worstA != null && worstB != null) {
      final anomalyCmp = compareAnomalies(worstA, worstB);
      if (anomalyCmp != 0) {
        return anomalyCmp;
      }
    } else if (worstA != worstB) {
      return worstA != null ? -1 : 1;
    }
    final idCmp = a.exerciseId.compareTo(b.exerciseId);
    if (idCmp != 0) {
      return idCmp;
    }
    return a.sex.compareTo(b.sex);
  }

  // Smaller rank sorts earlier: error (including loadError) -> warning -> pass.
  static int _statusRank(ClipAuditResult r) {
    if (r.hasErrors) return 0;
    if (r.hasWarnings) return 1;
    return 2;
  }
}

class _MutableRigCounts {
  int total = 0;
  int passed = 0;
  int warnings = 0;
  int errors = 0;
  int loadErrors = 0;
}
