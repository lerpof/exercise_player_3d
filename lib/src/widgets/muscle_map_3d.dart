import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/src/data/exercise_data_source.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/paint_solver.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/models/body_anatomy.dart';
import 'package:exercise_player_3d/src/models/exercise.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_theme.dart';
import 'package:exercise_player_3d/src/rendering/hit_tester.dart';
import 'package:exercise_player_3d/src/rendering/skin_image_cache.dart';
import 'package:exercise_player_3d/src/widgets/muscle_map_controller.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

/// Interactive pure-Flutter 3D standing anatomy viewer.
///
/// Renders a standing male or female 3D body highlighting normalized
/// [muscleActivations] (`[0.0, 1.0]`), supporting orbit/zoom gestures,
/// front/back camera presets via [MuscleMapController], reduced-motion
/// compliance, and tap-to-pick canonical muscle selection.
class MuscleMap3D extends StatefulWidget {
  /// Creates a [MuscleMap3D] widget.
  const MuscleMap3D({
    required this.dataSource,
    this.muscleActivations = const {},
    this.sex = ExerciseSex.male,
    this.selectedMuscle,
    this.controller,
    this.rigName,
    this.theme = ExerciseTheme.softBlue,
    this.accent = const Color(0xFFFF5A4E),
    this.autoOrbit = false,
    this.loadingBuilder,
    this.errorBuilder,
    this.onReady,
    this.onMuscleSelected,
    this.onError,
    super.key,
  });

  /// Data source used to load anatomy, rig, and skin assets.
  final ExerciseDataSource dataSource;

  /// Normalized per-muscle activation intensities in `[0.0, 1.0]`.
  final Map<String, double> muscleActivations;

  /// Body variant (`male` or `female`).
  final ExerciseSex sex;

  /// Selected canonical muscle name (ignored when [controller] is provided).
  final String? selectedMuscle;

  /// Optional imperative controller for muscle selection and camera presets.
  final MuscleMapController? controller;

  /// Optional rig asset name override (defaults to `anatomy.rig`).
  final String? rigName;

  /// Visual backdrop and lighting theme.
  final ExerciseTheme theme;

  /// Accent color for highlighted muscles.
  final Color accent;

  /// Whether the camera slowly orbits automatically when idle.
  final bool autoOrbit;

  /// Optional custom loading placeholder widget builder.
  final WidgetBuilder? loadingBuilder;

  /// Optional custom error placeholder widget builder.
  final Widget Function(BuildContext context, Object error)? errorBuilder;

  /// Called once the anatomy scene has loaded and is ready to render.
  final ValueChanged<BodyAnatomy>? onReady;

  /// Called when the user taps a muscle (`String`) or background (`null`).
  final ValueChanged<String?>? onMuscleSelected;

  /// Called when loading or parsing the muscle map fails.
  final void Function(Object error, StackTrace stackTrace)? onError;

  @override
  State<MuscleMap3D> createState() => _MuscleMap3DState();
}

class _MuscleMap3DState extends State<MuscleMap3D>
    with SingleTickerProviderStateMixin {
  final OrbitCamera _camera = OrbitCamera();
  final ExerciseRenderer _renderer = CanvasExerciseRenderer();
  final ValueNotifier<int> _paintTick = ValueNotifier<int>(0);

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  int _loadGeneration = 0;

  bool _loading = true;
  Object? _error;
  bool _disableAnimations = false;

  MuscleMapSceneAssets? _assets;
  SkinningEngine? _skin;
  ui.Image? _skinImage;
  ClipFraming? _frontFraming;
  ClipFraming? _backFraming;

  Float32List _paintWeights = Float32List(0);
  String? _lastPaintSelectedMuscle;
  int _lastCameraCommandVersion = 0;
  int _lastCameraResetVersion = 0;

  // Gesture state
  Offset? _lastFocalPoint;
  double _lastScale = 1;
  Size _viewportSize = Size.zero;

  String? get _effectiveSelectedMuscle => widget.controller != null
      ? widget.controller!.selectedMuscle
      : widget.selectedMuscle;

  bool get _shouldRunTicker =>
      _skin != null &&
      (_camera.isMoving ||
          (widget.autoOrbit && !_disableAnimations && !_camera.isManual));

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.controller?.addListener(_onControllerChanged);
    _lastCameraCommandVersion = widget.controller?.cameraCommandVersion ?? 0;
    _lastCameraResetVersion = widget.controller?.cameraResetVersion ?? 0;
    unawaited(_loadScene());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (_disableAnimations && _camera.isMoving) {
      _camera.tick(1, autoOrbit: false);
      _triggerRepaint();
    }
    _ensureTickerRunning();
  }

  @override
  void didUpdateWidget(covariant MuscleMap3D oldWidget) {
    super.didUpdateWidget(oldWidget);

    final controllerChanged = oldWidget.controller != widget.controller;
    if (controllerChanged) {
      oldWidget.controller?.removeListener(_onControllerChanged);
      widget.controller?.addListener(_onControllerChanged);
      _lastCameraCommandVersion = widget.controller?.cameraCommandVersion ?? 0;
      _lastCameraResetVersion = widget.controller?.cameraResetVersion ?? 0;
    }

    final reloadNeeded = oldWidget.dataSource != widget.dataSource ||
        oldWidget.sex != widget.sex ||
        oldWidget.rigName != widget.rigName;
    if (reloadNeeded) {
      unawaited(_loadScene());
      return;
    }

    if (controllerChanged &&
        _skin != null &&
        _assets != null &&
        _error == null) {
      final nextCtrl = widget.controller;
      if (nextCtrl != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.controller == nextCtrl &&
              _assets != null &&
              _error == null) {
            nextCtrl.syncFromViewer(
              isReady: true,
              availableMuscles: _assets!.anatomy.muscles,
            );
          }
        });
      }
    }

    final paintNeeded = !_activationsEqual(
          oldWidget.muscleActivations,
          widget.muscleActivations,
        ) ||
        _effectiveSelectedMuscle != _lastPaintSelectedMuscle;

    if (paintNeeded) {
      _recomputePaint();
      _triggerRepaint();
    } else if (oldWidget.theme != widget.theme ||
        oldWidget.accent != widget.accent) {
      _triggerRepaint();
    }

    _ensureTickerRunning();
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onControllerChanged);
    _ticker.dispose();
    _renderer.dispose();
    _skinImage?.dispose();
    _paintTick.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final ctrl = widget.controller;
    if (ctrl == null) return;

    var needsRepaint = false;
    if (_skin != null) {
      if (ctrl.cameraCommandVersion != _lastCameraCommandVersion) {
        _lastCameraCommandVersion = ctrl.cameraCommandVersion;
        _applyViewPreset(ctrl.pendingView);
        needsRepaint = true;
      }

      if (ctrl.cameraResetVersion != _lastCameraResetVersion) {
        _lastCameraResetVersion = ctrl.cameraResetVersion;
        _camera.reset(jump: _disableAnimations);
        needsRepaint = true;
      }
    }

    if (_effectiveSelectedMuscle != _lastPaintSelectedMuscle) {
      _recomputePaint();
      needsRepaint = true;
      if (mounted) {
        setState(() {});
      }
    }

    if (needsRepaint) {
      _triggerRepaint();
      _ensureTickerRunning();
    }
  }

  void _applyViewPreset(MuscleMapView? view) {
    final target = switch (view) {
      MuscleMapView.front => _frontFraming,
      MuscleMapView.back => _backFraming,
      null => null,
    };
    if (target != null) {
      _camera.animateTo(target, jump: _disableAnimations);
    }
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
      final assets = await widget.dataSource.loadMuscleMapScene(
        widget.sex,
        rigName: widget.rigName,
      );
      if (!mounted || gen != _loadGeneration) return;

      final decodedSkin = await SkinImageCache.shared.acquire(assets.skinBytes);
      if (!mounted || gen != _loadGeneration) {
        decodedSkin?.dispose();
        return;
      }

      _skinImage?.dispose();
      _skinImage = decodedSkin;
      _assets = assets;

      final skin = SkinningEngine.restPose(
        rig: assets.rig,
        rigName: assets.rigName,
      );
      _skin = skin;

      final framing = _computeFraming(skin.points);
      _frontFraming = framing.front;
      _backFraming = framing.back;
      _disableAnimations = MediaQuery.disableAnimationsOf(context);

      _camera.show(framing.front, framing.bounds);

      final ctrl = widget.controller;
      if (ctrl != null) {
        if (ctrl.cameraCommandVersion != _lastCameraCommandVersion) {
          _lastCameraCommandVersion = ctrl.cameraCommandVersion;
          _applyViewPreset(ctrl.pendingView);
        }
        if (ctrl.cameraResetVersion != _lastCameraResetVersion) {
          _lastCameraResetVersion = ctrl.cameraResetVersion;
          _camera.reset(jump: _disableAnimations);
        }
      }

      _recomputePaint();
      _triggerRepaint();

      ctrl?.syncFromViewer(
        isReady: true,
        availableMuscles: assets.anatomy.muscles,
      );

      setState(() {
        _loading = false;
        _error = null;
      });

      widget.onReady?.call(assets.anatomy);
      _ensureTickerRunning();
    } on Object catch (error, stackTrace) {
      if (!mounted || gen != _loadGeneration) return;
      _skinImage?.dispose();
      _skinImage = null;
      _skin = null;
      _assets = null;
      _ensureTickerRunning();
      widget.controller?.syncFromViewer(
        isReady: false,
        availableMuscles: const [],
      );
      setState(() {
        _loading = false;
        _error = error;
      });
      widget.onError?.call(error, stackTrace);
    }
  }

  static ({ClipFraming front, ClipFraming back, ClipBounds bounds})
      _computeFraming(Float32List points) {
    var minX = double.infinity;
    var minY = double.infinity;
    var minZ = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    var maxZ = double.negativeInfinity;

    for (var i = 0; i < points.length; i += 3) {
      final x = points[i];
      final y = points[i + 1];
      final z = points[i + 2];
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (z < minZ) minZ = z;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
      if (z > maxZ) maxZ = z;
    }

    if (!minX.isFinite) {
      minX = -0.5;
      minY = 0.0;
      minZ = -0.3;
      maxX = 0.5;
      maxY = 1.8;
      maxZ = 0.3;
    }

    final bounds = ClipBounds(
      min: Vector3(minX, minY, minZ),
      max: Vector3(maxX, maxY, maxZ),
    );
    final center = Vector3(
      (minX + maxX) * 0.5,
      (minY + maxY) * 0.5,
      (minZ + maxZ) * 0.5,
    );
    final spanY = maxY > minY ? maxY - minY : 1.0;
    final spanX = maxX > minX ? maxX - minX : 1.0;
    final height = math.max(0.2, spanY) * 1.12;
    final width = math.max(0.2, spanX) * 1.25;

    return (
      front: ClipFraming(
        center: center,
        from: Vector3(0, 0.08, 1)..normalize(),
        height: height,
        width: width,
      ),
      back: ClipFraming(
        center: center,
        from: Vector3(0, 0.08, -1)..normalize(),
        height: height,
        width: width,
      ),
      bounds: bounds,
    );
  }

  void _recomputePaint() {
    final skin = _skin;
    final anatomy = _assets?.anatomy;
    if (skin == null || anatomy == null) return;
    final selected = _effectiveSelectedMuscle;
    _lastPaintSelectedMuscle = selected;
    _paintWeights = PaintSolver.paintAnatomy(
      skin: skin,
      anatomy: anatomy,
      activations: widget.muscleActivations,
      selectedMuscle: selected,
    );
  }

  void _triggerRepaint() {
    _paintTick.value++;
  }

  void _ensureTickerRunning() {
    if (_shouldRunTicker && !_ticker.isActive) {
      _lastTick = Duration.zero;
      unawaited(_ticker.start());
    } else if (!_shouldRunTicker && _ticker.isActive) {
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

    final effectiveAutoOrbit = widget.autoOrbit && !_disableAnimations;
    final wasMoving = _camera.isMoving;
    _camera.tick(dt, autoOrbit: effectiveAutoOrbit);
    final moved = wasMoving ||
        _camera.isMoving ||
        (effectiveAutoOrbit && !_camera.isManual);

    if (moved) {
      _triggerRepaint();
    }
    if (!_shouldRunTicker) {
      _ticker.stop();
    }
  }

  void _onScaleStart(ScaleStartDetails details) {
    _lastFocalPoint = details.localFocalPoint;
    _lastScale = 1;
    _camera.takeControl();
    _ensureTickerRunning();
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final prev = _lastFocalPoint;
    if (prev != null && _viewportSize.width > 0 && _viewportSize.height > 0) {
      final delta = details.localFocalPoint - prev;
      final yaw = (delta.dx / _viewportSize.width) * 4.0;
      final pitch = (delta.dy / _viewportSize.height) * 3.0;
      _camera.drag(yaw, pitch);
    }
    _lastFocalPoint = details.localFocalPoint;

    if (details.pointerCount >= 2 &&
        details.scale != _lastScale &&
        _lastScale > 0) {
      _camera.zoom(details.scale / _lastScale);
      _lastScale = details.scale;
    }
    _triggerRepaint();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      _camera.takeControl();
      final factor = event.scrollDelta.dy > 0 ? 0.92 : 1.08;
      _camera.zoom(factor);
      _triggerRepaint();
      _ensureTickerRunning();
    }
  }

  void _onTapUp(TapUpDetails details) {
    if (widget.onMuscleSelected == null) return;
    final skin = _skin;
    final anatomy = _assets?.anatomy;
    if (skin == null || anatomy == null || _viewportSize.isEmpty) return;

    final hitMuscle = ExerciseHitTester.pickAnatomyMuscle(
      localPosition: details.localPosition,
      viewportSize: _viewportSize,
      camera: _camera,
      skin: skin,
      anatomy: anatomy,
      activations: widget.muscleActivations,
      selectedMuscle: _effectiveSelectedMuscle,
    );
    widget.onMuscleSelected!(hitMuscle);
  }

  static bool _activationsEqual(Map<String, double> a, Map<String, double> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key)) return false;
      final other = b[entry.key]!;
      if (entry.value != other && !(entry.value.isNaN && other.isNaN)) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return widget.errorBuilder?.call(context, _error!) ??
          Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Unable to load muscle map: $_error',
                textAlign: TextAlign.center,
              ),
            ),
          );
    }

    if (_loading || _skin == null || _assets == null) {
      return widget.loadingBuilder?.call(context) ??
          ColoredBox(color: widget.theme.middle);
    }

    final selected = _effectiveSelectedMuscle;
    final label = (selected != null && selected.isNotEmpty)
        ? 'Interactive 3D muscle map (${widget.sex.key}), selected: $selected'
        : 'Interactive 3D muscle map (${widget.sex.key})';

    return Semantics(
      label: label,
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
                painter: _MuscleMapScenePainter(
                  repaint: _paintTick,
                  renderer: _renderer,
                  skin: _skin!,
                  camera: _camera,
                  paintWeights: () => _paintWeights,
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

class _MuscleMapScenePainter extends CustomPainter {
  _MuscleMapScenePainter({
    required Listenable repaint,
    required this.renderer,
    required this.skin,
    required this.camera,
    required this.paintWeights,
    required this.theme,
    required this.accent,
    required this.skinImage,
  }) : super(repaint: repaint);

  final ExerciseRenderer renderer;
  final SkinningEngine skin;
  final OrbitCamera camera;
  final Float32List Function() paintWeights;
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
        camera: camera,
        equipment: const [],
        paintWeights: paintWeights(),
        theme: theme,
        accent: accent,
        isMistakeHighlight: false,
        skinImage: skinImage,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _MuscleMapScenePainter oldDelegate) =>
      oldDelegate.skin != skin ||
      oldDelegate.theme != theme ||
      oldDelegate.accent != accent ||
      oldDelegate.skinImage != skinImage;
}
