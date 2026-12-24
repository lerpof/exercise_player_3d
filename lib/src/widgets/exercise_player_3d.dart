import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/src/data/exercise_data_source.dart';
import 'package:exercise_player_3d/src/engine/equipment_solver.dart';
import 'package:exercise_player_3d/src/engine/paint_solver.dart';
import 'package:exercise_player_3d/src/engine/playback_engine.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/models/exercise.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_theme.dart';
import 'package:exercise_player_3d/src/rendering/hit_tester.dart';
import 'package:exercise_player_3d/src/widgets/exercise_player_controller.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:vector_math/vector_math_64.dart' as vmath;

/// Interactive pure-Flutter 3D animated exercise player widget.
///
/// Renders `TTF1` exercise clips with dual-quaternion + linear-blend skinning,
/// equipment, muscle isolation, coaching mistake comparison, orbit/zoom
/// gestures, and tap-to-pick muscle selection.
class ExercisePlayer3D extends StatefulWidget {
  /// Creates an [ExercisePlayer3D] widget.
  ///
  /// Either [exerciseId] or [exercise] must be provided.
  const ExercisePlayer3D({
    required this.dataSource,
    this.exerciseId,
    this.exercise,
    this.sex = ExerciseSex.male,
    this.controller,
    this.playing = true,
    this.speed = 1,
    this.frame,
    this.mistake,
    this.wrong = false,
    this.muscle = 0,
    this.theme = ExerciseTheme.softBlue,
    this.accent = const Color(0xFFFF5A4E),
    this.loadingBuilder,
    this.errorBuilder,
    this.onReady,
    this.onFrame,
    this.onMuscle,
    this.onError,
    super.key,
  }) : assert(
          exerciseId != null || exercise != null,
          'Either exerciseId or exercise must be provided.',
        );

  /// Data source used to load clips, rigs, equipment, and skin textures.
  final ExerciseDataSource dataSource;

  /// Exercise slug (e.g. `'barbell-bench-press'`). Optional if [exercise] is set.
  final String? exerciseId;

  /// Optional catalog metadata for the exercise (provides muscle activation
  /// shares and accessibility name).
  final Exercise? exercise;

  /// Body variant (`male` or `female`).
  final ExerciseSex sex;

  /// Optional imperative controller for playback, seeking, and camera reset.
  final ExercisePlayerController? controller;

  /// Whether playback runs automatically (ignored when [controller] is provided).
  final bool playing;

  /// Playback speed multiplier (`1.0` = nominal FPS).
  final double speed;

  /// Optional controlled frame index. When non-null, jumps playback to this frame.
  final int? frame;

  /// Active coaching mistake to focus on (ignored when [controller] is provided).
  final ExerciseMistake? mistake;

  /// Whether to show the wrong form for [mistake] (`false` shows good form at the guide).
  final bool wrong;

  /// Highlighted muscle group (`0` = all muscles, `1..N` = isolated muscle).
  final int muscle;

  /// Visual backdrop and lighting theme.
  final ExerciseTheme theme;

  /// Accent color for highlighted muscles and mistake spots.
  final Color accent;

  /// Optional custom loading placeholder widget builder.
  final WidgetBuilder? loadingBuilder;

  /// Optional custom error placeholder widget builder.
  final Widget Function(BuildContext context, Object error)? errorBuilder;

  /// Called once the exercise scene has loaded and is ready to render.
  final ValueChanged<ExerciseClip>? onReady;

  /// Called whenever the active integer frame changes during playback.
  final ValueChanged<int>? onFrame;

  /// Called when the user taps a muscle group on the 3D body (`0` = background/reset, `1..N` = muscle).
  final ValueChanged<int>? onMuscle;

  /// Called when loading or parsing the exercise fails.
  final void Function(Object error, StackTrace stackTrace)? onError;

  @override
  State<ExercisePlayer3D> createState() => _ExercisePlayer3DState();
}

class _ExercisePlayer3DState extends State<ExercisePlayer3D>
    with SingleTickerProviderStateMixin {
  final PlaybackEngine _playback = PlaybackEngine();
  final ExerciseRenderer _renderer = CanvasExerciseRenderer();
  final ValueNotifier<int> _paintTick = ValueNotifier<int>(0);

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  int _loadGeneration = 0;

  bool _loading = true;
  Object? _error;

  ExerciseSceneAssets? _assets;
  SkinningEngine? _skin;
  ui.Image? _skinImage;
  VertexRing? _vertexRing;

  // Equipment instances & transforms rebuilt on scene load and updated per pose.
  final List<RenderEquipmentInstance> _equipmentInstances = [];
  RenderEquipmentInstance? _barPropInstance;
  final List<(int jointIndex, EquipmentTransform transform)> _propJointInstances =
      [];
  final List<EquipmentTransform> _rigidTransforms = [];
  final List<EquipmentTransform> _movingPartTransforms = [];

  Float32List _paintWeights = Float32List(0);
  bool _paintDirty = true;
  bool _isMistakeHighlight = false;
  int _lastReportedFrame = -1;
  int _lastCameraResetVersion = 0;

  // Gesture state
  Offset? _lastFocalPoint;
  double _lastScale = 1;
  Size _viewportSize = Size.zero;

  String get _effectiveExerciseId => widget.exerciseId ?? widget.exercise!.id;
  bool get _effectivePlaying => widget.controller?.isPlaying ?? widget.playing;
  double get _effectiveSpeed => widget.controller?.speed ?? widget.speed;
  ExerciseMistake? get _effectiveMistake =>
      widget.controller != null ? widget.controller!.mistake : widget.mistake;
  bool get _effectiveWrong =>
      widget.controller != null ? widget.controller!.wrong : widget.wrong;
  int get _effectiveMuscle => widget.controller?.selectedMuscle ?? widget.muscle;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.controller?.addListener(_onControllerChanged);
    _lastCameraResetVersion = widget.controller?.cameraResetVersion ?? 0;
    unawaited(_loadScene());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    _playback.still = disableAnimations;
  }

  @override
  void didUpdateWidget(covariant ExercisePlayer3D oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onControllerChanged);
      widget.controller?.addListener(_onControllerChanged);
      _lastCameraResetVersion = widget.controller?.cameraResetVersion ?? 0;
    }

    final prevId = oldWidget.exerciseId ?? oldWidget.exercise!.id;
    final reloadNeeded = prevId != _effectiveExerciseId ||
        oldWidget.sex != widget.sex ||
        oldWidget.dataSource != widget.dataSource;

    if (reloadNeeded) {
      unawaited(_loadScene());
      return;
    }

    if (oldWidget.muscle != widget.muscle ||
        oldWidget.exercise != widget.exercise) {
      _paintDirty = true;
    }

    _syncPlaybackConfig();
    if (widget.frame != null && widget.frame != oldWidget.frame) {
      _playback.seek(widget.frame!);
      _poseAndRepaint();
    } else if (_paintDirty) {
      _recomputePaint();
      _triggerRepaint();
    } else if (oldWidget.theme != widget.theme ||
        oldWidget.accent != widget.accent) {
      _triggerRepaint();
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onControllerChanged);
    _ticker.dispose();
    _skinImage?.dispose();
    _renderer.dispose();
    _paintTick.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final ctrl = widget.controller;
    if (ctrl == null) return;

    if (ctrl.cameraResetVersion != _lastCameraResetVersion) {
      _lastCameraResetVersion = ctrl.cameraResetVersion;
      _playback.camera.reset(jump: _playback.still);
      _ensureTickerRunning();
    }

    final seekFrame = ctrl.consumePendingSeek();
    if (seekFrame != null) {
      _playback.seek(seekFrame);
    }

    _paintDirty = true;
    _syncPlaybackConfig();
    _poseAndRepaint();
  }

  void _syncPlaybackConfig() {
    _playback
      ..playing = _effectivePlaying
      ..speed = _effectiveSpeed;

    final prevMistake = _playback.mistake;
    final prevWrong = _playback.wrong;
    _playback.compare(_effectiveMistake, wrong: _effectiveWrong);
    if (prevMistake?.id != _playback.mistake?.id ||
        prevWrong != _playback.wrong) {
      _paintDirty = true;
    }
    _ensureTickerRunning();
  }

  Future<void> _loadScene() async {
    final gen = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final assets = await widget.dataSource.loadScene(
        _effectiveExerciseId,
        widget.sex,
      );
      if (!mounted || gen != _loadGeneration) return;

      ui.Image? decodedSkin;
      if (assets.skinBytes.isNotEmpty) {
        try {
          final codec = await ui.instantiateImageCodec(assets.skinBytes);
          final frameInfo = await codec.getNextFrame();
          decodedSkin = frameInfo.image;
          codec.dispose();
        } on Object {
          // Allow rendering without skin texture if bytes are synthetic/unrecognized.
          decodedSkin = null;
        }
      }
      if (!mounted || gen != _loadGeneration) {
        decodedSkin?.dispose();
        return;
      }

      _skinImage?.dispose();
      _skinImage = decodedSkin;
      _assets = assets;

      final skin = SkinningEngine(clip: assets.clip, rig: assets.rig);
      _skin = skin;
      _vertexRing = null;

      _buildEquipmentInstances(assets, skin);

      _playback
        ..playing = _effectivePlaying
        ..speed = _effectiveSpeed
        ..still = MediaQuery.disableAnimationsOf(context)
        ..show(skin)
        ..compare(_effectiveMistake, wrong: _effectiveWrong);

      if (widget.frame != null) {
        _playback.seek(widget.frame!);
      }

      _paintDirty = true;
      _lastReportedFrame = -1;
      _poseAndRepaint();

      widget.controller?.syncFromPlayer(
        isReady: true,
        frame: _playback.frame,
        frameCount: _playback.frameCount,
        steps: _playback.steps,
      );

      setState(() {
        _loading = false;
        _error = null;
      });

      widget.onReady?.call(assets.clip);
      _ensureTickerRunning();
    } on Object catch (error, stackTrace) {
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = error;
      });
      widget.onError?.call(error, stackTrace);
    }
  }

  void _buildEquipmentInstances(
    ExerciseSceneAssets assets,
    SkinningEngine skin,
  ) {
    _equipmentInstances.clear();
    _barPropInstance = null;
    _propJointInstances.clear();
    _rigidTransforms.clear();
    _movingPartTransforms.clear();

    final h = assets.clip.header;
    final eqMap = assets.equipment;

    // 1. Stationary equipment at origin
    if (h.stationary != null && eqMap.containsKey(h.stationary)) {
      _equipmentInstances.add(
        RenderEquipmentInstance(
          mesh: eqMap[h.stationary]!,
          transform: EquipmentTransform(),
        ),
      );
    }

    // 2. Positioned stationary pieces
    for (final piece in h.pieces) {
      final mesh = eqMap[piece.name];
      if (mesh == null) continue;
      _equipmentInstances.add(
        RenderEquipmentInstance(
          mesh: mesh,
          transform: EquipmentTransform(
            position: vmath.Vector3.copy(piece.position),
            rotation: vmath.Quaternion.copy(piece.rotation)..normalize(),
          ),
        ),
      );
    }

    // 3. Moving prop (either held by propJoints or following <path>Bar)
    if (h.prop != null && eqMap.containsKey(h.prop)) {
      final propMesh = eqMap[h.prop]!;
      if (skin.propJoints.isNotEmpty) {
        for (final jointIdx in skin.propJoints) {
          final tr = EquipmentTransform();
          _propJointInstances.add((jointIdx, tr));
          _equipmentInstances.add(
            RenderEquipmentInstance(mesh: propMesh, transform: tr),
          );
        }
      } else {
        final inst = RenderEquipmentInstance(
          mesh: propMesh,
          transform: EquipmentTransform(),
        );
        _barPropInstance = inst;
        _equipmentInstances.add(inst);
      }
    }

    // 4. Moving rigid machine parts
    for (final rigidName in h.rigid) {
      final mesh = eqMap[rigidName];
      final tr = EquipmentTransform();
      _rigidTransforms.add(tr);
      if (mesh != null) {
        _equipmentInstances.add(
          RenderEquipmentInstance(mesh: mesh, transform: tr),
        );
      }
    }

    // 5. Procedural primitive parts (fixed or moving)
    for (final part in h.parts) {
      final mesh = PrimitiveMeshFactory.build(part.shape, part.color);
      final tr = EquipmentTransform(
        scale: vmath.Vector3(part.width, 1, part.depth),
      );
      if (!part.isMoving) {
        final s = part.fixedStart!;
        final e = part.fixedEnd!;
        tr.stretchBetween([s.x, s.y, s.z, e.x, e.y, e.z], 0);
      } else {
        _movingPartTransforms.add(tr);
      }
      _equipmentInstances.add(
        RenderEquipmentInstance(mesh: mesh, transform: tr),
      );
    }
  }

  void _updateEquipmentTransforms(SkinningEngine skin) {
    final barInst = _barPropInstance;
    if (barInst != null) {
      barInst.transform.position.setFrom(skin.bar);
    }

    for (final (jointIdx, tr) in _propJointInstances) {
      skin.hold(jointIdx, tr.position, tr.rotation);
    }

    for (var i = 0; i < _rigidTransforms.length; i++) {
      final off = i * 7;
      if (off + 6 < skin.places.length) {
        _rigidTransforms[i].setFromPose7(skin.places, off);
      }
    }

    for (var i = 0; i < _movingPartTransforms.length; i++) {
      final off = i * 6;
      if (off + 5 < skin.ends.length) {
        _movingPartTransforms[i].stretchBetween(skin.ends, off);
      }
    }
  }

  void _recomputePaint() {
    final skin = _skin;
    if (skin == null) return;
    _paintDirty = false;

    final mistake = _playback.mistake;
    final guide = _playback.guide();
    if (mistake != null && guide?.radius != null) {
      _vertexRing ??= VertexRing(skin);
      final spot = PaintSolver.paintSpot(
        skin,
        mistake.region,
        guide!.radius!,
        ring: _vertexRing,
      );
      if (spot != null) {
        _paintWeights = spot;
        _isMistakeHighlight = true;
        return;
      }
    }

    _isMistakeHighlight = false;
    final muscleCount =
        (skin.clip.header.counts.length - 1).clamp(0, 64);
    final opacity = <double>[
      for (var i = 0; i < muscleCount; i++)
        if (widget.exercise != null && i < widget.exercise!.muscles.length)
          widget.exercise!.muscles[i].share
        else
          1.0,
    ];
    _paintWeights = PaintSolver.paintMuscles(
      skin,
      opacity,
      selected: _effectiveMuscle,
    );
  }

  void _poseAndRepaint() {
    final skin = _skin;
    if (skin == null) return;

    skin.pose(_playback.frame, weights: _playback.weights);
    _updateEquipmentTransforms(skin);
    if (_paintDirty) {
      _recomputePaint();
    }

    final currentFrame = _playback.frame;
    if (currentFrame != _lastReportedFrame) {
      _lastReportedFrame = currentFrame;
      widget.controller?.syncFromPlayer(
        isReady: true,
        frame: currentFrame,
        frameCount: _playback.frameCount,
        steps: _playback.steps,
      );
      widget.onFrame?.call(currentFrame);
    }

    _triggerRepaint();
  }

  void _triggerRepaint() {
    _paintTick.value++;
  }

  void _ensureTickerRunning() {
    if (_playback.isActive && !_ticker.isActive) {
      _lastTick = Duration.zero;
      unawaited(_ticker.start());
    } else if (!_playback.isActive && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    if (_lastTick == Duration.zero) {
      _lastTick = elapsed;
      return;
    }
    final dt = ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _lastTick = elapsed;

    final poseChanged = _playback.tick(dt);
    if (poseChanged) {
      _poseAndRepaint();
    } else if (_playback.isActive) {
      _triggerRepaint();
    } else {
      _ticker.stop();
    }
  }

  void _onScaleStart(ScaleStartDetails details) {
    _lastFocalPoint = details.localFocalPoint;
    _lastScale = 1;
    _playback.camera.takeControl();
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final prev = _lastFocalPoint;
    if (prev != null && _viewportSize.width > 0 && _viewportSize.height > 0) {
      final delta = details.localFocalPoint - prev;
      final yaw = (delta.dx / _viewportSize.width) * 4.0;
      final pitch = (delta.dy / _viewportSize.height) * 3.0;
      _playback.camera.drag(yaw, pitch);
    }
    _lastFocalPoint = details.localFocalPoint;

    if (details.pointerCount >= 2 && details.scale != _lastScale && _lastScale > 0) {
      _playback.camera.zoom(details.scale / _lastScale);
      _lastScale = details.scale;
    }
    _triggerRepaint();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      _playback.camera.takeControl();
      final factor = event.scrollDelta.dy > 0 ? 0.92 : 1.08;
      _playback.camera.zoom(factor);
      _triggerRepaint();
    }
  }

  void _onTapUp(TapUpDetails details) {
    final skin = _skin;
    if (skin == null || _viewportSize.isEmpty) return;

    final hitMuscle = ExerciseHitTester.pickMuscle(
      localPosition: details.localPosition,
      viewportSize: _viewportSize,
      camera: _playback.camera,
      skin: skin,
    );
    widget.onMuscle?.call(hitMuscle);
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return widget.errorBuilder?.call(context, _error!) ??
          Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Unable to load exercise: $_error',
                textAlign: TextAlign.center,
              ),
            ),
          );
    }

    if (_loading || _skin == null || _assets == null) {
      return widget.loadingBuilder?.call(context) ??
          const Center(child: CircularProgressIndicator.adaptive());
    }

    final label = widget.exercise?.name ?? _effectiveExerciseId;

    return Semantics(
      label: '3D exercise animation: $label',
      hint: 'Drag to orbit, pinch to zoom, tap a muscle to inspect',
      child: LayoutBuilder(
        builder: (context, constraints) {
          _viewportSize = constraints.biggest;
          return Listener(
            onPointerSignal: _onPointerSignal,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: _onScaleStart,
              onScaleUpdate: _onScaleUpdate,
              onTapUp: _onTapUp,
              child: CustomPaint(
                size: Size.infinite,
                painter: _ExerciseScenePainter(
                  repaint: _paintTick,
                  renderer: _renderer,
                  skin: _skin!,
                  playback: _playback,
                  equipment: _equipmentInstances,
                  paintWeights: () => _paintWeights,
                  isMistakeHighlight: () => _isMistakeHighlight,
                  theme: widget.theme,
                  accent: widget.accent,
                  skinImage: _skinImage,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ExerciseScenePainter extends CustomPainter {
  _ExerciseScenePainter({
    required Listenable repaint,
    required this.renderer,
    required this.skin,
    required this.playback,
    required this.equipment,
    required this.paintWeights,
    required this.isMistakeHighlight,
    required this.theme,
    required this.accent,
    required this.skinImage,
  }) : super(repaint: repaint);

  final ExerciseRenderer renderer;
  final SkinningEngine skin;
  final PlaybackEngine playback;
  final List<RenderEquipmentInstance> equipment;
  final Float32List Function() paintWeights;
  final bool Function() isMistakeHighlight;
  final ExerciseTheme theme;
  final Color accent;
  final ui.Image? skinImage;

  @override
  void paint(Canvas canvas, Size size) {
    renderer.render(
      canvas,
      size,
      RenderSceneData(
        skin: skin,
        camera: playback.camera,
        equipment: equipment,
        paintWeights: paintWeights(),
        theme: theme,
        accent: accent,
        isMistakeHighlight: isMistakeHighlight(),
        skinImage: skinImage,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _ExerciseScenePainter oldDelegate) =>
      oldDelegate.skin != skin ||
      oldDelegate.theme != theme ||
      oldDelegate.accent != accent ||
      oldDelegate.skinImage != skinImage;
}
