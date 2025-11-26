import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import '../utils/face_mask_painters.dart';
import '../utils/utils.dart';
import 'home_screen.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<StatefulWidget> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> with TickerProviderStateMixin {
  dynamic _scanResults;
  CameraController? _camera;
  dynamic _currentDetector = Detector.face;
  bool _isDetecting = false;
  bool shouldShowDialog = false;
  CameraLensDirection _direction = CameraLensDirection.front;
  int _errorCount = 0;
  bool _cameraInitialized = false;
  bool _isDisposed = false;

  // Prevent concurrent camera initialization
  bool _initializingCamera = false;

  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;
  late AnimationController _fadeController;
  late Animation<double> _fadeAnimation;

  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableTracking: true,
      enableContours: true,
      enableClassification: true,
    ),
  );

  @override
  void initState() {
    super.initState();
    _initializeAnimations();
    _initializeCamera();
  }

  void _initializeAnimations() {
    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.1).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _fadeController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );

    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _fadeController, curve: Curves.easeOut),
    );

    _fadeController.forward();
  }

  Future<void> _initializeCamera() async {
    // Prevent re-entrance
    if (_isDisposed || _initializingCamera) return;
    _initializingCamera = true;

    try {
      // Safety: ensure binding is ready
      if (WidgetsFlutterBinding.ensureInitialized()
          .platformDispatcher
          .views
          .isEmpty) {
        _initializingCamera = false;
        return;
      }

      final CameraDescription description = await ScannerUtils.getCamera(_direction);

      ImageFormatGroup formatGroup;
      if (Platform.isAndroid) {
        formatGroup = ImageFormatGroup.yuv420;
        if (kDebugMode) {
          print('Initializing camera with YUV420 format for Android');
        }
      } else {
        formatGroup = ImageFormatGroup.bgra8888;
      }

      // If disposed while fetching camera description, bail out
      if (_isDisposed) {
        _initializingCamera = false;
        return;
      }

      // Dispose old controller safely if present
      if (_camera != null) {
        try {
          await _camera?.stopImageStream();
        } catch (_) {}
        try {
          await _camera?.dispose();
        } catch (_) {}
        _camera = null;
      }

      _camera = CameraController(
        description,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: formatGroup,
      );

      // Initialize camera controller
      await _camera?.initialize();

      // If widget got disposed during init, clean up and return
      if (!mounted || _isDisposed) {
        try {
          await _camera?.dispose();
        } catch (_) {}
        _camera = null;
        _initializingCamera = false;
        return;
      }

      // Start streaming images
      await _camera?.startImageStream((CameraImage image) async {
        // Guard: if disposed or not the correct detector or already detecting -> skip
        if (_isDisposed || _currentDetector != Detector.face) return;
        if (_camera == null) return;
        if (!_camera!.value.isInitialized) return;
        if (_isDetecting) return;

        _isDetecting = true;

        try {
          final results = await ScannerUtils.detect(
            image: image,
            detectInImage: _faceDetector.processImage,
            imageRotation: description.sensorOrientation,
          );

          if (!mounted || _isDisposed) return;

          if (_currentDetector != null && results != null) {
            setState(() {
              _scanResults = results;
              _errorCount = 0;
            });
          }
        } catch (e) {
          _errorCount++;
          if (kDebugMode) {
            print('Detection error (#$_errorCount): $e');
          }
          if (_errorCount > 10 && !_isDisposed) {
            if (kDebugMode) print('Too many errors, attempting camera reinitialization...');
            await _reinitializeCamera();
          }
        } finally {
          // small delay to limit CPU usage and allow UI to breathe
          try {
            await Future.delayed(const Duration(milliseconds: 150));
          } catch (_) {}
          _isDetecting = false;
        }
      });

      // Mark initialized and update UI
      if (mounted && !_isDisposed) {
        setState(() {
          _cameraInitialized = true;
          _errorCount = 0;
        });
      }
    } catch (e) {
      if (kDebugMode) {
        print('Camera initialization error: $e');
      }

      if (!_cameraInitialized && !_isDisposed) {
        await _tryLowResolutionFallback();
      }
    } finally {
      _initializingCamera = false;
    }
  }

  Future<void> _tryLowResolutionFallback() async {
    if (_isDisposed || _initializingCamera) return;

    _initializingCamera = true;
    try {
      if (kDebugMode) print('Trying fallback with lowest resolution...');

      final CameraDescription description = await ScannerUtils.getCamera(_direction);

      // Dispose any existing controller
      if (_camera != null) {
        try {
          await _camera?.stopImageStream();
        } catch (_) {}
        try {
          await _camera?.dispose();
        } catch (_) {}
        _camera = null;
      }

      _camera = CameraController(
        description,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.yuv420
            : ImageFormatGroup.bgra8888,
      );

      await _camera?.initialize();

      if (mounted && !_isDisposed) {
        setState(() {
          _cameraInitialized = true;
        });
      }
    } catch (e) {
      if (kDebugMode) print('Fallback initialization failed: $e');
    } finally {
      _initializingCamera = false;
    }
  }

  Future<void> _reinitializeCamera() async {
    if (_isDisposed) return;

    _errorCount = 0;
    // Stop stream and dispose safely
    try {
      await _camera?.stopImageStream();
    } catch (e) {
      if (kDebugMode) print('stopImageStream error during reinit: $e');
    }
    try {
      await _camera?.dispose();
    } catch (e) {
      if (kDebugMode) print('dispose error during reinit: $e');
    }

    if (!mounted || _isDisposed) return;

    setState(() {
      _camera = null;
      _scanResults = null;
      _cameraInitialized = false;
    });

    // small delay before reinit to avoid tight loops
    await Future.delayed(const Duration(milliseconds: 500));
    if (!_isDisposed) {
      await _initializeCamera();
    }
  }

  void _handleEyesClosed() {
    if (_isDisposed) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!shouldShowDialog && mounted && !_isDisposed) {
        setState(() {
          shouldShowDialog = true;
        });
        _showDialog();
      }
    });
  }

  void _showDialog() {
    if (shouldShowDialog && !_isDisposed) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext context) {
          return Dialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(30),
            ),
            elevation: 0,
            backgroundColor: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.all(30),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.deepPurple.shade700,
                    Colors.purple.shade500,
                  ],
                ),
                borderRadius: BorderRadius.circular(30),
                boxShadow: [
                  BoxShadow(
                    color: Colors.deepPurple.withOpacity(0.4),
                    blurRadius: 30,
                    offset: const Offset(0, 15),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.2),
                          blurRadius: 15,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Icon(
                      Icons.check_circle,
                      color: Colors.deepPurple.shade700,
                      size: 50,
                    ),
                  ),
                  const SizedBox(height: 25),
                  const Text(
                    'Success!',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'YOU BLINKED!',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 15),
                  Text(
                    'The task is complete.\nYou successfully triggered the action.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w400,
                      color: Colors.white.withOpacity(0.9),
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 30),
                  Container(
                    width: double.infinity,
                    height: 55,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(30),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.2),
                          blurRadius: 10,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () {
                          Get.offAll(() => const HomeScreen());
                          setState(() {
                            shouldShowDialog = false;
                          });
                        },
                        borderRadius: BorderRadius.circular(30),
                        child: Center(
                          child: Text(
                            'Continue',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: Colors.deepPurple.shade700,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    }
  }

  Widget _buildResults() {
    Widget noResultsText = Center(
      child: ScaleTransition(
        scale: _pulseAnimation,
        child: Container(
          padding: const EdgeInsets.all(25),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: [
                Colors.deepPurple.shade400.withOpacity(0.3),
                Colors.purple.shade300.withOpacity(0.3),
              ],
            ),
          ),
          child: const Icon(
            Icons.remove_red_eye_outlined,
            color: Colors.white,
            size: 40,
          ),
        ),
      ),
    );

    if (_scanResults == null ||
        _camera == null ||
        !_camera!.value.isInitialized ||
        _isDisposed) {
      return noResultsText;
    }

    CustomPainter painter;

    final Size imageSize = Size(
      _camera!.value.previewSize!.height,
      _camera!.value.previewSize!.width,
    );

    final List<Face> faces =
    _scanResults is List ? _scanResults.cast<Face>() : [];

    painter = FaceMask(
      imageSize,
      faces,
      _handleEyesClosed,
    );

    return CustomPaint(
      painter: painter,
    );
  }

  Widget _buildImage() {
    if (_camera == null || !_camera!.value.isInitialized || _isDisposed) {
      return Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.deepPurple.shade900,
              Colors.purple.shade700,
            ],
          ),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ScaleTransition(
                scale: _pulseAnimation,
                child: Container(
                  padding: const EdgeInsets.all(30),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withOpacity(0.1),
                    border: Border.all(
                      color: Colors.white.withOpacity(0.3),
                      width: 2,
                    ),
                  ),
                  child: const Icon(
                    Icons.camera_alt_rounded,
                    color: Colors.white,
                    size: 50,
                  ),
                ),
              ),
              const SizedBox(height: 30),
              const Text(
                'Initializing camera...',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints.expand(),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // Camera Preview with null and disposed checks
          if (_camera != null && _camera!.value.isInitialized && !_isDisposed)
            FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: _camera!.value.previewSize!.height,
                height: _camera!.value.previewSize!.width,
                child: CameraPreview(_camera!),
              ),
            ),

          // Face Detection Overlay
          _buildResults(),

          // Top Gradient Overlay
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              height: 180,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withOpacity(0.6),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),

          // Bottom Info Panel
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: FadeTransition(
              opacity: _fadeAnimation,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.deepPurple.shade900.withOpacity(0.95),
                      Colors.deepPurple.shade900.withOpacity(0.8),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.7, 1.0],
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.info_outline,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            "Position your face clearly within the frame",
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w500,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 15),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(25),
                        border: Border.all(
                          color: Colors.white.withOpacity(0.3),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ScaleTransition(
                            scale: _pulseAnimation,
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                color: Colors.greenAccent,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.greenAccent,
                                    blurRadius: 8,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          const Text(
                            'Scanning Active',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleCameraDirection() async {
    if (_isDisposed) return;

    _direction = _direction == CameraLensDirection.back
        ? CameraLensDirection.front
        : CameraLensDirection.back;

    // Stop and dispose existing controller safely
    try {
      await _camera?.stopImageStream();
    } catch (e) {
      if (kDebugMode) print('Error stopping stream on toggle: $e');
    }

    try {
      await _camera?.dispose();
    } catch (e) {
      if (kDebugMode) print('Error disposing camera on toggle: $e');
    }

    if (!mounted || _isDisposed) return;

    setState(() {
      _camera = null;
      _scanResults = null;
      _cameraInitialized = false;
      _errorCount = 0;
    });

    await _initializeCamera();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: Container(
          margin: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.3),
            shape: BoxShape.circle,
          ),
          child: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        actions: [
          Container(
            margin: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.3),
              shape: BoxShape.circle,
            ),
            child: IconButton(
              icon: Icon(
                _direction == CameraLensDirection.back
                    ? Icons.camera_front_rounded
                    : Icons.camera_rear_rounded,
                color: Colors.white,
                size: 24,
              ),
              onPressed: _toggleCameraDirection,
            ),
          ),
        ],
      ),
      body: _buildImage(),
    );
  }

  @override
  void dispose() {
    // mark disposed first
    _isDisposed = true;

    // dispose animations
    try {
      _pulseController.dispose();
    } catch (_) {}
    try {
      _fadeController.dispose();
    } catch (_) {}

    // clean up async resources safely and sequentially
    _disposeAsyncResources();

    _currentDetector = null;
    super.dispose();
  }

  // Helper to dispose camera and detector asynchronously
  Future<void> _disposeAsyncResources() async {
    // Stop image stream and dispose camera
    try {
      if (_camera != null) {
        try {
          await _camera?.stopImageStream();
        } catch (e) {
          if (kDebugMode) print('Error stopping image stream during dispose: $e');
        }

        try {
          await _camera?.dispose();
        } catch (e) {
          if (kDebugMode) print('Error disposing camera during dispose: $e');
        }

        _camera = null;
      }
    } catch (e) {
      if (kDebugMode) print('Unexpected error disposing camera: $e');
    }

    // Close the face detector
    try {
      await _faceDetector.close();
    } catch (e) {
      if (kDebugMode) print('Error closing face detector: $e');
    }
  }
}
