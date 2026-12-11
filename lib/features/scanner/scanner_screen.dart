import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';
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

  // Batch Session items & 3-step pipeline state
  final List<CardItem> _batchItems = [];
  final Set<String> _sessionCardUids = {};
  String? _lastScannedUid;
  DateTime _lastScanHoldTime = DateTime.fromMillisecondsSinceEpoch(0);

  CardItem? _lastRecognizedToastCard;
  Timer? _toastTimer;

  final TextRecognizer _textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
  late final ObjectDetector _objectDetector;
  final TCGdexClient _tcgClient = TCGdexClient();

  DateTime _lastScanTime = DateTime.fromMillisecondsSinceEpoch(0);
  StageLatencyMetrics? _lastLatencyMetrics;

  // In-memory lookup cache
  final Map<String, dynamic> _lookupCache = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    final options = ObjectDetectorOptions(
      mode: DetectionMode.stream,
      classifyObjects: true,
      multipleObjects: true,
    );
    _objectDetector = ObjectDetector(options: options);

    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopStream();
    _controller?.dispose();
    _textRecognizer.close();
    _objectDetector.close();
    _toastTimer?.cancel();
    super.dispose();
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
    if (now.difference(_lastScanTime).inMilliseconds < 150) return; // Drop-latest / throttle ~150ms
    _lastScanTime = now;
    _isBusy = true;

    final stopwatchTotal = Stopwatch()..start();
    final stopwatchSharpness = Stopwatch()..start();

    try {
      int sharpnessMs = 0;
      if (image.planes.isNotEmpty) {
        final yPlane = image.planes[0];
        final variance = ImageSharpnessEvaluator.computeLaplacianVariance(
          yPlane.bytes,
          image.width,
          image.height,
        );
        stopwatchSharpness.stop();
        sharpnessMs = stopwatchSharpness.elapsedMilliseconds;

        if (variance < 8.0) {
          _isBusy = false;
          return;
        }
      } else {
        stopwatchSharpness.stop();
        sharpnessMs = stopwatchSharpness.elapsedMilliseconds;
      }

      final stopwatchOcr = Stopwatch()..start();
      final inputImage = _inputImageFromCameraImage(image);
      if (inputImage == null) {
        _isBusy = false;
        return;
      }

      final detectedObjects = await _objectDetector.processImage(inputImage);
      if (detectedObjects.length > 1) {
        final List<List<double>> boxes = detectedObjects.map((obj) {
          final b = obj.boundingBox;
          return [b.left, b.top, b.right, b.bottom];
        }).toList();

        for (int i = 0; i < boxes.length; i++) {
          for (int j = i + 1; j < boxes.length; j++) {
            BoundingBoxOverlapHelper.computeIoU(boxes[i], boxes[j]);
          }
        }
      }

      final recognizedText = await _textRecognizer.processImage(inputImage);
      final List<String> lines = [];

      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          lines.add(line.text);
        }
      }

      final parsed = CardTextParser.parse(lines);
      stopwatchOcr.stop();
      final ocrMs = stopwatchOcr.elapsedMilliseconds;

      int visionMs = 0;
      CardTextParserResult finalParsed = parsed;

      if (!finalParsed.isValid || finalParsed.collectorNumber == null) {
        final stopwatchVision = Stopwatch()..start();
        await _callVisionApiFallback(image);
        stopwatchVision.stop();
        visionMs = stopwatchVision.elapsedMilliseconds;
      }

      stopwatchTotal.stop();
      if (mounted) {
        setState(() {
          _lastLatencyMetrics = StageLatencyMetrics(
            sharpnessCheckMs: sharpnessMs,
            objectDetectionOcrMs: ocrMs,
            visionApiMs: visionMs,
            totalMs: stopwatchTotal.elapsedMilliseconds,
          );
        });
      }

      if (finalParsed.isValid && finalParsed.name != null) {
        final cardName = finalParsed.name!;
        final collectorNum = CardTextParser.sanitizeCollectorNumber(finalParsed.collectorNumber);
        final hp = finalParsed.hp;
        final attacks = finalParsed.attacks;
        final cardUid = ScanResult.generateUid(cardName, collectorNum, hp, attacks);

        final scanResult = ScanResult(
          cardUid: cardUid,
          name: cardName,
          collectorNumber: collectorNum,
          cardTreatment: 'standard',
          hp: hp,
          attacks: attacks,
          autoCommit: cardName.isNotEmpty,
          confidence: collectorNum != null ? 0.96 : 0.82,
        );

        await onCardScanned(scanResult);
      }
    } catch (e) {
      debugPrint('Scanner processing error: $e');
    } finally {
      _isBusy = false;
    }
  }

  Future<Map<String, dynamic>?> _callVisionApiFallback(CameraImage image) async {
    const visionPrompt = '''
You are a Pokémon TCG Pokédex card scanner. Scan ONLY crisp, unblurred parts of the Pokémon card—never guess or hallucinate text under foil glare, blur, or obstruction.
Strict Rules:
- Output null for collector_number whenever any digit, letter prefix, or slash in the bottom-left or bottom-right corner is uncertain or obscured by foil glare.
- Extract exact card title, card_treatment (standard, gold_secret_rare, full_art, shiny_vault, rainbow_rare, alt_art), hp, and visible attacks.
- Return valid JSON only.
''';
    try {
      if (visionPrompt.isEmpty) return null;
      return null;
    } catch (_) {
      return null;
    }
  }

  String _normalizeNumber(String numStr) {
    final cleaned = numStr.trim().toUpperCase();
    if (cleaned.startsWith('SV') || cleaned.startsWith('TG') || cleaned.startsWith('GG') || cleaned.startsWith('RC') || cleaned.startsWith('SWSH') || cleaned.startsWith('SVP') || cleaned.startsWith('SL') || cleaned.startsWith('H')) {
      return cleaned.replaceAll(' ', '');
    }
    final parts = cleaned.split('/');
    if (parts.isNotEmpty) {
      final leftNum = int.tryParse(parts[0].replaceAll(RegExp(r'[^0-9]'), ''));
      if (leftNum != null) {
        if (parts.length > 1) {
          return '$leftNum/${parts[1].trim()}';
        }
        return leftNum.toString();
      }
    }
    return cleaned;
  }

  Future<void> onCardScanned(ScanResult result) async {
    final now = DateTime.now();

    // 1. Frame-hold cooldown: ignore camera holding still on the same card for 2.5s
    if (result.cardUid == _lastScannedUid &&
        now.difference(_lastScanHoldTime).inMilliseconds < 2500) {
      return;
    }
    _lastScannedUid = result.cardUid;
    _lastScanHoldTime = now;

    HapticFeedback.lightImpact();
    if (mounted) {
      setState(() => _isBorderGreen = true);
    }
    await Future.delayed(const Duration(milliseconds: 150));
    if (mounted) {
      setState(() => _isBorderGreen = false);
    }

    // 2 & 3. Execute lookup, duplicate check, and batch auto-upload
    final isGoldOrFullArt = result.cardTreatment == 'gold_secret_rare' ||
        result.cardTreatment == 'full_art' ||
        result.cardTreatment == 'alt_art' ||
        result.cardTreatment == 'rainbow_rare';

    await _executeCardSearchAndSave(
      result.name,
      result.collectorNumber,
      hp: result.hp,
      attacks: result.attacks,
      isGoldOrFullArt: isGoldOrFullArt,
    );
  }

  Future<void> _executeCardSearchAndSave(String cardName, String? collectorNo, {int? hp, List<String>? attacks, bool isGoldOrFullArt = false}) async {
    final searchQuery = cardName;
    if (searchQuery.isEmpty) return;

    final cacheKey = '$cardName|$collectorNo|$hp';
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

    if (results.isEmpty) return;

    List<dynamic> matches = results;

    // 1. Narrow down by collector number if valid and not null
    if (collectorNo != null && collectorNo.isNotEmpty && matches.length > 1) {
      final targetNum = _normalizeNumber(collectorNo);
      final numMatches = matches.where((c) {
        final localId = c['localId']?.toString() ?? '';
        return _normalizeNumber(localId) == targetNum || localId.toLowerCase().contains(collectorNo.toLowerCase());
      }).toList();
      if (numMatches.isNotEmpty) {
        matches = numMatches;
      }
    }

    // 2. Narrow down by visual variant / rarity if multiple matches
    if (isGoldOrFullArt && matches.length > 1) {
      final artMatches = matches.where((c) {
        final name = (c['name'] ?? '').toString().toLowerCase();
        return name.contains('gold') || name.contains('secret') || name.contains('alt') || name.contains('full') || name.contains('vmax') || name.contains('vstar');
      }).toList();
      if (artMatches.isNotEmpty) {
        matches = artMatches;
      }
    }

    // 3. AUTO-UPLOAD if narrowed to 1 match or top match
    if (matches.length == 1 || matches.isNotEmpty) {
      final selected = matches.first as Map<String, dynamic>;
      await _handleBatchAutoUpload(selected);
      return;
    }

    await _showVariantPickerModal(matches);
  }

  Future<void> _handleBatchAutoUpload(Map<String, dynamic> cardData) async {
    final name = cardData['name'] ?? 'Unknown';
    final localId = cardData['localId'] ?? '';
    final key = '${name.toLowerCase()}_${localId.toLowerCase()}';

    if (_sessionCardUids.contains(key)) {
      final addDuplicate = await _showDuplicateWarningDialog(cardName: name, collectorNumber: localId);
      if (!addDuplicate) return;
    }

    _sessionCardUids.add(key);
    await _processSelectedCard(cardData);
  }

  Future<bool> _showDuplicateWarningDialog({required String cardName, required String collectorNumber}) async {
    if (!mounted) return false;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1C1C1E),
          title: const Text('Duplicate Card in Batch', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          content: Text('"$cardName" (No. $collectorNumber) is already in this batch session.\n\nAdd another copy (+1) or skip?', style: const TextStyle(color: Colors.white70)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Skip', style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEAB308), foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add Copy (+1)', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
    return res ?? false;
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
            final lowPrice = pMap['low'] ?? pMap['market'] ?? pMap['mid'] ?? pMap['high'];
            if (lowPrice != null) return (lowPrice as num).toDouble();
          }
        }
      }
      final cardmarket = cardData['cardmarket'];
      if (cardmarket != null && cardmarket['prices'] != null) {
        final prices = cardmarket['prices'] as Map<String, dynamic>;
        final lowPrice = prices['lowPrice'] ?? prices['averageSellPrice'] ?? prices['trendPrice'] ?? prices['average1'];
        if (lowPrice != null) return (lowPrice as num).toDouble();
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
                                          onPressed: () async {
                                            if (item.quantity > 1) {
                                              final newQty = item.quantity - 1;
                                              await DatabaseHelper.instance.updateQuantity(item.id!, newQty);
                                              setModalState(() {
                                                _batchItems[index] = item.copyWith(quantity: newQty);
                                              });
                                              setState(() {});
                                            } else if (item.id != null) {
                                              await DatabaseHelper.instance.deleteCard(item.id!);
                                              setModalState(() {
                                                _batchItems.removeAt(index);
                                              });
                                              setState(() {});
                                            }
                                          },
                                        ),
                                        Text('${item.quantity}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontFamily: 'monospace')),
                                        IconButton(
                                          icon: const Icon(Icons.add_circle_outline, color: Color(0xFF7CFFB2), size: 20),
                                          onPressed: () async {
                                            final newQty = item.quantity + 1;
                                            if (item.id != null) {
                                              await DatabaseHelper.instance.updateQuantity(item.id!, newQty);
                                              setModalState(() {
                                                _batchItems[index] = item.copyWith(quantity: newQty);
                                              });
                                              setState(() {});
                                            }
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
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_permissionDenied) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.camera_alt_outlined, color: Colors.white54, size: 64),
                const SizedBox(height: 16),
                const Text(
                  'Camera Permission Required',
                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Cardex needs camera access to scan and identify Pokémon cards.',
                  style: TextStyle(color: Colors.white54, fontSize: 14),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEAB308), foregroundColor: Colors.black),
                  onPressed: _initCamera,
                  child: const Text('Grant Permission'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (!_isInitialized || _controller == null) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFFEAB308)),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Full-frame Camera Preview (No restrictive blue box overlay)
          Center(
            child: CameraPreview(_controller!),
          ),

          // Green flash border on successful scan lock
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              border: Border.all(
                color: _isBorderGreen ? const Color(0xFF7CFFB2) : Colors.transparent,
                width: 4.0,
              ),
            ),
          ),

          // Top Bar Controls
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white24, width: 1.5),
                    ),
                    child: IconButton(
                      icon: Icon(_isTorchOn ? Icons.flash_on : Icons.flash_off, color: _isTorchOn ? const Color(0xFFEAB308) : Colors.white, size: 20),
                      onPressed: _toggleTorch,
                    ),
                  ),
                  if (_lastLatencyMetrics != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Text(
                        '⚡ ${_lastLatencyMetrics!.totalMs}ms (${_lastLatencyMetrics!.sharpnessCheckMs}s|${_lastLatencyMetrics!.objectDetectionOcrMs}o)',
                        style: const TextStyle(color: Color(0xFF7CFFB2), fontSize: 10, fontFamily: 'monospace'),
                      ),
                    ),
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white24, width: 1.5),
                    ),
                    child: IconButton(
                      icon: const Icon(Icons.flip_camera_ios, color: Colors.white, size: 20),
                      onPressed: _switchCamera,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Toast Banner for Last Recognized Card
          if (_lastRecognizedToastCard != null)
            Positioned(
              top: 90,
              left: 20,
              right: 20,
              child: AnimatedOpacity(
                opacity: _lastRecognizedToastCard != null ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 300),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10201A),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF7CFFB2), width: 1.5),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 10, offset: const Offset(0, 4)),
                    ],
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 40,
                          height: 55,
                          child: _lastRecognizedToastCard!.localImagePath.startsWith('/') && File(_lastRecognizedToastCard!.localImagePath).existsSync()
                              ? Image.file(File(_lastRecognizedToastCard!.localImagePath), fit: BoxFit.cover)
                              : Image.network(_lastRecognizedToastCard!.localImagePath, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Icon(Icons.style, color: Colors.white54)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '✓ Scanned & Added!',
                              style: TextStyle(color: Color(0xFF7CFFB2), fontWeight: FontWeight.bold, fontSize: 11),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _lastRecognizedToastCard!.name,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '\$${_lastRecognizedToastCard!.priceUsd?.toStringAsFixed(2) ?? '0.00'} • Qty: ${_lastRecognizedToastCard!.quantity}',
                              style: const TextStyle(color: Colors.white70, fontSize: 11, fontFamily: 'monospace'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Bottom Batch Session Bar
          Positioned(
            bottom: 30,
            left: 20,
            right: 20,
            child: GestureDetector(
              onTap: _openBatchSessionModal,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1C1C1E).withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFEAB308), width: 1.5),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: 12, offset: const Offset(0, 6)),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: const Color(0xFFEAB308),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: Text(
                              '${_batchItems.fold<int>(0, (sum, i) => sum + i.quantity)}',
                              style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Batch Session',
                              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                            ),
                            Text(
                              'Tap to review scanned cards',
                              style: TextStyle(color: Colors.white54, fontSize: 11),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const Icon(Icons.chevron_right, color: Color(0xFFEAB308)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
