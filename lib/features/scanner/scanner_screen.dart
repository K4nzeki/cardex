import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../data/api/tcgdex_client.dart';
import '../../data/db/database_helper.dart';
import '../../models/card_item.model.dart';
import 'scan_parser.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> with WidgetsBindingObserver {
  CameraController? _controller;
  List<CameraDescription> _cameras = [];
  int _selectedCameraIndex = 0;
  bool _isInitialized = false;
  bool _permissionDenied = false;
  bool _isTorchOn = false;
  bool _isBusy = false;
  bool _isBorderGreen = false;

  // Batch Session items
  final List<CardItem> _batchItems = [];
  CardItem? _lastRecognizedToastCard;
  Timer? _toastTimer;

  final TextRecognizer _textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
  final TCGdexClient _tcgClient = TCGdexClient();
  final ScanLockDetector _lockDetector = ScanLockDetector();

  DateTime _lastScanTime = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastScannedKey;

  // In-memory lookup cache
  final Map<String, dynamic> _lookupCache = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _stopStream();
    } else if (state == AppLifecycleState.resumed && mounted) {
      _startStream();
    }
  }

  Future<void> _initCamera() async {
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      if (mounted) {
        setState(() => _permissionDenied = true);
      }
      return;
    }

    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) return;

      await _setupCameraController(_cameras[_selectedCameraIndex]);
    } catch (_) {
      if (mounted) {
        setState(() => _permissionDenied = true);
      }
    }
  }

  Future<void> _setupCameraController(CameraDescription camera) async {
    if (_controller != null) {
      await _stopStream();
      await _controller!.dispose();
    }

    _controller = CameraController(
      camera,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );

    try {
      await _controller!.initialize();
      try {
        await _controller!.setFocusMode(FocusMode.auto);
        await _controller!.setFocusPoint(const Offset(0.5, 0.5));
      } catch (_) {}

      if (_isTorchOn) {
        try {
          await _controller!.setFlashMode(FlashMode.torch);
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          _isInitialized = true;
          _permissionDenied = false;
        });
        _startStream();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _permissionDenied = true);
      }
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2) return;
    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    setState(() => _isInitialized = false);
    await _setupCameraController(_cameras[_selectedCameraIndex]);
  }

  Future<void> _startStream() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (_controller!.value.isStreamingImages) return;

    try {
      await _controller!.startImageStream(_processCameraImage);
    } catch (_) {}
  }

  Future<void> _stopStream() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (_controller!.value.isStreamingImages) {
      try {
        await _controller!.stopImageStream();
      } catch (_) {}
    }
  }

  Future<void> _toggleTorch() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    try {
      _isTorchOn = !_isTorchOn;
      await _controller!.setFlashMode(_isTorchOn ? FlashMode.torch : FlashMode.off);
      setState(() {});
    } catch (_) {}
  }

  Future<void> _processCameraImage(CameraImage image) async {
    if (_isBusy) return;

    final now = DateTime.now();
    if (now.difference(_lastScanTime).inMilliseconds < 250) return; // Throttle ~250ms
    _lastScanTime = now;
    _isBusy = true;

    try {
      final inputImage = _inputImageFromCameraImage(image);
      if (inputImage == null) return;

      final recognizedText = await _textRecognizer.processImage(inputImage);
      final List<String> lines = [];

      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          lines.add(line.text);
        }
      }

      final parsed = CardTextParser.parse(lines);

      if (parsed.isValid) {
        final lockTriggered = _lockDetector.processFrame(parsed);

        if (lockTriggered && parsed.key != _lastScannedKey) {
          _lastScannedKey = parsed.key;
          await _handleContinuousScan(parsed);
        }
      } else {
        _lockDetector.reset();
      }
    } catch (e) {
      debugPrint('OCR processing error: $e');
    } finally {
      _isBusy = false;
    }
  }

  InputImage? _inputImageFromCameraImage(CameraImage image) {
    if (_controller == null) return null;
    final camera = _controller!.description;
    final sensorOrientation = camera.sensorOrientation;

    InputImageRotation rotation = InputImageRotation.rotation0deg;
    switch (sensorOrientation) {
      case 90:
        rotation = InputImageRotation.rotation90deg;
        break;
      case 180:
        rotation = InputImageRotation.rotation180deg;
        break;
      case 270:
        rotation = InputImageRotation.rotation270deg;
        break;
      case 0:
      default:
        rotation = InputImageRotation.rotation0deg;
        break;
    }

    final format = Platform.isAndroid ? InputImageFormat.nv21 : InputImageFormat.bgra8888;

    if (Platform.isAndroid && image.planes.length >= 2) {
      final yPlane = image.planes[0];
      final uvPlane = image.planes[1];

      final yBytes = yPlane.bytes;
      final uvBytes = uvPlane.bytes;

      final allBytes = Uint8List(yBytes.length + uvBytes.length);
      allBytes.setRange(0, yBytes.length, yBytes);
      allBytes.setRange(yBytes.length, yBytes.length + uvBytes.length, uvBytes);

      return InputImage.fromBytes(
        bytes: allBytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: format,
          bytesPerRow: yPlane.bytesPerRow,
        ),
      );
    }

    return InputImage.fromBytes(
      bytes: image.planes.first.bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes.first.bytesPerRow,
      ),
    );
  }

  Future<void> _handleContinuousScan(CardTextParserResult parsed) async {
    HapticFeedback.lightImpact();

    if (mounted) {
      setState(() => _isBorderGreen = true);
    }
    await Future.delayed(const Duration(milliseconds: 150));
    if (mounted) {
      setState(() => _isBorderGreen = false);
    }

    final cardName = parsed.name;
    final collectorNo = parsed.collectorNumber;
    final searchQuery = cardName ?? collectorNo ?? '';
    if (searchQuery.isEmpty) return;

    final cacheKey = '$cardName|$collectorNo';
    List<dynamic> results = [];

    if (_lookupCache.containsKey(cacheKey)) {
      final cached = _lookupCache[cacheKey];
      if (cached is List && cached.isNotEmpty) {
        results = cached;
      }
    } else {
      results = await _tcgClient.searchCards(searchQuery);
      if (results.isNotEmpty) {
        _lookupCache[cacheKey] = results;
      }
    }

    if (results.isNotEmpty && mounted) {
      Map<String, dynamic>? selectedCard;

      if (collectorNo != null) {
        final cleanCollectorNo = collectorNo.replaceAll(' ', '').toLowerCase();
        final exactMatches = results.where((c) {
          final localId = c['localId']?.toString().replaceAll(' ', '').toLowerCase() ?? '';
          return localId == cleanCollectorNo || cleanCollectorNo.contains(localId) || localId.contains(cleanCollectorNo);
        }).toList();

        if (exactMatches.length == 1) {
          selectedCard = exactMatches.first as Map<String, dynamic>;
        } else if (exactMatches.length > 1) {
          await _showVariantPickerModal(exactMatches);
          return;
        } else if (results.length == 1) {
          selectedCard = results.first as Map<String, dynamic>;
        } else {
          await _showVariantPickerModal(results);
          return;
        }
      } else if (results.length == 1) {
        selectedCard = results.first as Map<String, dynamic>;
      } else {
        await _showVariantPickerModal(results);
        return;
      }

      await _processSelectedCard(selectedCard);
    }

    Timer(const Duration(milliseconds: 1500), () {
      _lastScannedKey = null;
    });
  }

  Future<void> _showVariantPickerModal(List<dynamic> cards) async {
    if (!mounted) return;
    final chosen = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: const Color(0xFF17171A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Color(0xFF2A2A30), width: 2.0),
      ),
      builder: (ctx) {
        return Container(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Select Exact Card Variant / Set',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.builder(
                  itemCount: cards.length,
                  itemBuilder: (context, index) {
                    final card = cards[index] as Map<String, dynamic>;
                    final name = card['name'] ?? 'Unknown';
                    final setName = card['set']?['name'] ?? 'Set ---';
                    final localId = card['localId'] ?? '';
                    final imageUrl = card['image'];
                    final price = _extractPrice(card, 'Normal');

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0E0E10),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF2A2A30), width: 1.5),
                      ),
                      child: ListTile(
                        leading: imageUrl != null
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.network('$imageUrl/low.webp', width: 40, height: 55, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Icon(Icons.style, color: Colors.white54)),
                              )
                            : const Icon(Icons.style, color: Colors.white54),
                        title: Text(name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                        subtitle: Text('$setName • No. $localId', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                        trailing: Text(
                          price != null ? '\$${price.toStringAsFixed(2)}' : 'N/A',
                          style: const TextStyle(color: Color(0xFF7CFFB2), fontWeight: FontWeight.bold, fontFamily: 'monospace', fontSize: 13),
                        ),
                        onTap: () => Navigator.pop(ctx, card),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );

    if (chosen != null && mounted) {
      await _processSelectedCard(chosen);
    }
  }

  Future<void> _processSelectedCard(Map<String, dynamic> cardData) async {
    final cardId = cardData['id'] ?? 'unknown';
    final cardDetail = await _tcgClient.getCardDetail(cardId) ?? cardData;

    final rawImageUrl = cardDetail['image'] ?? cardData['image'];
    final price = _extractPrice(cardDetail, 'Normal') ?? _extractPrice(cardData, 'Normal');
    final firstDex = (cardDetail['dexId'] as List?)?.first as int?;
    final setName = cardDetail['set']?['name'] ?? cardData['set']?['name'] ?? cardData['setName'] ?? 'Special Set';
    final localId = cardDetail['localId'] ?? cardData['localId'];
    final cardName = cardDetail['name'] ?? cardData['name'] ?? 'Unknown';

    String localPath = rawImageUrl != null ? '$rawImageUrl/high.webp' : '';
    try {
      if (rawImageUrl != null) {
        localPath = await _downloadOfficialImage(cardId, rawImageUrl) ?? localPath;
      }
    } catch (_) {}

    late final CardItem cardToSave;
    setState(() {
      final existingIndex = _batchItems.indexWhere((item) => item.cardId == cardId && item.variant == 'Normal');
      if (existingIndex >= 0) {
        final existing = _batchItems[existingIndex];
        _batchItems[existingIndex] = existing.copyWith(quantity: existing.quantity + 1);
        cardToSave = _batchItems[existingIndex];
        _lastRecognizedToastCard = cardToSave;
      } else {
        final newItem = CardItem(
          cardId: cardId,
          name: cardName,
          setName: setName,
          collectorNumber: localId,
          dexId: firstDex,
          variant: 'Normal',
          localImagePath: localPath,
          priceUsd: price,
          quantity: 1,
          scannedAt: DateTime.now().millisecondsSinceEpoch,
        );
        _batchItems.insert(0, newItem);
        cardToSave = newItem;
        _lastRecognizedToastCard = newItem;
      }
    });

    await DatabaseHelper.instance.insertOrUpdateCard(cardToSave);

    _showToastBanner();
  }

  void _showToastBanner() {
    _toastTimer?.cancel();
    setState(() {});
    _toastTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _lastRecognizedToastCard = null);
      }
    });
  }

  double? _extractPrice(Map<String, dynamic> cardData, String variant) {
    try {
      final tcgplayer = cardData['tcgplayer'];
      if (tcgplayer != null && tcgplayer['prices'] != null) {
        final prices = tcgplayer['prices'] as Map<String, dynamic>;
        for (final pMap in prices.values) {
          if (pMap is Map<String, dynamic>) {
            final market = pMap['market'] ?? pMap['mid'] ?? pMap['low'] ?? pMap['high'];
            if (market != null) return (market as num).toDouble();
          }
        }
      }
      final cardmarket = cardData['cardmarket'];
      if (cardmarket != null && cardmarket['prices'] != null) {
        final prices = cardmarket['prices'] as Map<String, dynamic>;
        final avg = prices['averageSellPrice'] ?? prices['trendPrice'] ?? prices['lowPrice'] ?? prices['average1'];
        if (avg != null) return (avg as num).toDouble();
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _downloadOfficialImage(String cardId, String imageUrl) async {
    try {
      final cleanUrl = imageUrl.endsWith('/') ? imageUrl.substring(0, imageUrl.length - 1) : imageUrl;
      final webpUrl = '$cleanUrl/high.webp';
      var response = await http.get(Uri.parse(webpUrl)).timeout(const Duration(seconds: 8));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final docDir = await getApplicationDocumentsDirectory();
        final relPath = 'cards/$cardId.webp';
        final file = File('${docDir.path}/$relPath');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(response.bodyBytes);
        return relPath;
      }
    } catch (_) {}
    return null;
  }

  void _openBatchSessionModal() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF17171A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Color(0xFF2A2A30), width: 2.0),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final totalCount = _batchItems.fold<int>(0, (sum, item) => sum + item.quantity);
            final totalValue = _batchItems.fold<double>(0.0, (sum, item) => sum + ((item.priceUsd ?? 0.0) * item.quantity));

            return Container(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Current Batch Session',
                        style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.pop(modalCtx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10201A),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF7CFFB2), width: 1.5),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        Text('Cards: $totalCount', style: const TextStyle(color: Color(0xFF7CFFB2), fontWeight: FontWeight.bold, fontFamily: 'monospace')),
                        Container(width: 1, height: 20, color: const Color(0xFF7CFFB2).withValues(alpha: 0.5)),
                        Text('Est. Value: \$${totalValue.toStringAsFixed(2)}', style: const TextStyle(color: Color(0xFF7CFFB2), fontWeight: FontWeight.bold, fontFamily: 'monospace')),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  Expanded(
                    child: _batchItems.isEmpty
                        ? const Center(
                            child: Text(
                              'No cards scanned in this session yet.\nSlide cards underneath the camera!',
                              style: TextStyle(color: Colors.white54, fontSize: 14),
                              textAlign: TextAlign.center,
                            ),
                          )
                        : ListView.builder(
                            itemCount: _batchItems.length,
                            itemBuilder: (context, index) {
                              final item = _batchItems[index];
                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0E0E10),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFF2A2A30), width: 1.5),
                                ),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: SizedBox(
                                        width: 44,
                                        height: 60,
                                        child: item.localImagePath.startsWith('/') && File(item.localImagePath).existsSync()
                                            ? Image.file(File(item.localImagePath), fit: BoxFit.cover)
                                            : item.localImagePath.startsWith('http')
                                                ? Image.network(item.localImagePath, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Icon(Icons.style, color: Colors.white54))
                                                : const Icon(Icons.style, color: Colors.white54),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.name,
                                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            'No. ${item.collectorNumber ?? '---'} • ${item.variant}',
                                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '\$${item.priceUsd?.toStringAsFixed(2) ?? '0.00'} each',
                                            style: const TextStyle(color: Color(0xFF7CFFB2), fontSize: 12, fontFamily: 'monospace'),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Row(
                                      children: [
                                        IconButton(
                                          icon: const Icon(Icons.remove_circle_outline, color: Colors.white54, size: 20),
                                          onPressed: () {
                                            setModalState(() {
                                              if (item.quantity > 1) {
                                                _batchItems[index] = item.copyWith(quantity: item.quantity - 1);
                                              } else {
                                                _batchItems.removeAt(index);
                                              }
                                            });
                                            setState(() {});
                                          },
                                        ),
                                        Text(
                                          '${item.quantity}',
                                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.add_circle_outline, color: Color(0xFF2196F3), size: 20),
                                          onPressed: () {
                                            setModalState(() {
                                              _batchItems[index] = item.copyWith(quantity: item.quantity + 1);
                                            });
                                            setState(() {});
                                          },
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 16),

                  if (_batchItems.isNotEmpty)
                    _ScaleButton(
                      onTap: () async {
                        for (final item in _batchItems) {
                          await DatabaseHelper.instance.insertOrUpdateCard(item);
                        }
                        if (!modalCtx.mounted) return;
                        _batchItems.clear();
                        Navigator.pop(modalCtx);
                        setState(() {});
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2196F3),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: const Center(
                          child: Text(
                            'Save Batch to Collection',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _openManualSearchDialog() {
    final textController = TextEditingController();

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF17171A),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFF2A2A30), width: 2.0),
          ),
          title: const Text('Manual Card Search', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          content: TextField(
            controller: textController,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: 'Enter card name or set number',
              hintStyle: TextStyle(color: Colors.white38),
              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
              focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF2196F3))),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2196F3), foregroundColor: Colors.white),
              onPressed: () async {
                final query = textController.text.trim();
                if (query.isNotEmpty) {
                  Navigator.pop(dialogCtx);
                  final results = await _tcgClient.searchCards(query);
                  if (mounted && results.isNotEmpty) {
                    if (results.length == 1) {
                      await _processSelectedCard(results.first as Map<String, dynamic>);
                    } else {
                      await _showVariantPickerModal(results);
                    }
                  }
                }
              },
              child: const Text('Search'),
            ),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _toastTimer?.cancel();
    _stopStream();
    _controller?.dispose();
    _textRecognizer.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_permissionDenied) {
      return Scaffold(
        backgroundColor: const Color(0xFF0E0E10),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.camera_alt_outlined, color: Colors.white38, size: 64),
                const SizedBox(height: 16),
                const Text(
                  'Camera Permission Required',
                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Cardex requires camera access to automatically scan trading cards.',
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                _ScaleButton(
                  onTap: () => _initCamera(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2196F3),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: const Text('Grant Permission', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (!_isInitialized || _controller == null) {
      return const Scaffold(
        backgroundColor: Color(0xFF0E0E10),
        body: Center(child: CircularProgressIndicator(color: Color(0xFF2196F3))),
      );
    }

    final totalBatchCount = _batchItems.fold<int>(0, (sum, item) => sum + item.quantity);
    final totalBatchValue = _batchItems.fold<double>(0.0, (sum, item) => sum + ((item.priceUsd ?? 0.0) * item.quantity));

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          CameraPreview(_controller!),

          Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 260,
              height: 364,
              decoration: BoxDecoration(
                border: Border.all(
                  color: _isBorderGreen ? const Color(0xFF4CAF50) : const Color(0xFF2196F3),
                  width: _isBorderGreen ? 4.0 : 2.5,
                ),
                borderRadius: BorderRadius.circular(16),
                color: Colors.black.withValues(alpha: 0.03),
              ),
              child: Stack(
                children: [
                  Positioned(
                    top: 8,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white24, width: 1.0),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                color: Color(0xFF7CFFB2),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'Scanning...',
                              style: TextStyle(color: Color(0xFF7CFFB2), fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          Positioned(
            top: 48,
            left: 16,
            right: 16,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _ScaleButton(
                  onTap: _openBatchSessionModal,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF17171A).withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFF7CFFB2), width: 1.5),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.layers, color: Color(0xFF7CFFB2), size: 16),
                        const SizedBox(width: 8),
                        Text(
                          '$totalBatchCount cards • \$${totalBatchValue.toStringAsFixed(2)}',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13, fontFamily: 'monospace'),
                        ),
                      ],
                    ),
                  ),
                ),

                Row(
                  children: [
                    if (_cameras.length > 1) ...[
                      _ScaleButton(
                        onTap: _switchCamera,
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: const Color(0xFF17171A).withValues(alpha: 0.9),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white24, width: 1.5),
                          ),
                          child: const Icon(Icons.cameraswitch, color: Colors.white, size: 20),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    _ScaleButton(
                      onTap: _toggleTorch,
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: _isTorchOn ? const Color(0xFFFFEB3B) : const Color(0xFF17171A).withValues(alpha: 0.9),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white24, width: 1.5),
                        ),
                        child: Icon(
                          _isTorchOn ? Icons.flash_on : Icons.flash_off,
                          color: _isTorchOn ? Colors.black : Colors.white,
                          size: 20,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          Positioned(
            bottom: 30,
            left: 16,
            right: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_lastRecognizedToastCard != null)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF17171A).withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF4CAF50), width: 2.0),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.5),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 50,
                          decoration: BoxDecoration(
                            color: const Color(0xFF0E0E10),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: _lastRecognizedToastCard!.localImagePath.startsWith('/') && File(_lastRecognizedToastCard!.localImagePath).existsSync()
                                ? Image.file(File(_lastRecognizedToastCard!.localImagePath), fit: BoxFit.cover)
                                : const Icon(Icons.style, color: Colors.white54, size: 20),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'CARD RECOGNIZED & ADDED',
                                style: TextStyle(color: Color(0xFF4CAF50), fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.0),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _lastRecognizedToastCard!.name,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'No. ${_lastRecognizedToastCard!.collectorNumber ?? '---'} • \$${_lastRecognizedToastCard!.priceUsd?.toStringAsFixed(2) ?? 'N/A'}',
                                style: const TextStyle(color: Color(0xFF7CFFB2), fontSize: 12, fontFamily: 'monospace'),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.visibility, color: Colors.white70),
                          onPressed: _openBatchSessionModal,
                        ),
                      ],
                    ),
                  ),

                _ScaleButton(
                  onTap: _openManualSearchDialog,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF17171A).withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: Colors.white24, width: 1.5),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.search, color: Colors.white, size: 18),
                        SizedBox(width: 8),
                        Text(
                          'Search manually',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScaleButton extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  const _ScaleButton({required this.child, required this.onTap});

  @override
  State<_ScaleButton> createState() => _ScaleButtonState();
}

class _ScaleButtonState extends State<_ScaleButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _isPressed = true),
      onTapUp: (_) => setState(() => _isPressed = false),
      onTapCancel: () => setState(() => _isPressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _isPressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 150),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: widget.child,
      ),
    );
  }
}
