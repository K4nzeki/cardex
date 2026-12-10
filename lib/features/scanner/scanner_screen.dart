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
  bool _isInitialized = false;
  bool _permissionDenied = false;
  bool _isTorchOn = false;
  bool _isBusy = false;
  bool _isLocked = false;
  bool _isBorderGreen = false;
  bool _showNotRecognized = false;
  String _liveOcrText = '';

  final TextRecognizer _textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
  final TCGdexClient _tcgClient = TCGdexClient();
  final ScanLockDetector _lockDetector = ScanLockDetector();

  DateTime _lastScanTime = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _notRecognizedTimer;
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
      final cameras = await availableCameras();
      if (cameras.isEmpty) return;

      final camera = cameras.first;
      _controller = CameraController(
        camera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
      );

      await _controller!.initialize();
      // Set auto focus and center focus point if supported
      try {
        await _controller!.setFocusMode(FocusMode.auto);
        await _controller!.setFocusPoint(const Offset(0.5, 0.5));
      } catch (_) {}

      if (mounted) {
        setState(() {
          _isInitialized = true;
          _permissionDenied = false;
        });
        _startStream();
        _resetNotRecognizedTimer();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _permissionDenied = true);
      }
    }
  }

  void _resetNotRecognizedTimer() {
    _notRecognizedTimer?.cancel();
    setState(() => _showNotRecognized = false);
    _notRecognizedTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && !_isLocked) {
        setState(() => _showNotRecognized = true);
      }
    });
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
    if (_isBusy || _isLocked) return;

    final now = DateTime.now();
    if (now.difference(_lastScanTime).inMilliseconds < 220) return; // Throttle to ~220ms
    _lastScanTime = now;
    _isBusy = true;

    try {
      final inputImage = _inputImageFromCameraImage(image);
      if (inputImage == null) {
        return;
      }

      final recognizedText = await _textRecognizer.processImage(inputImage);
      final List<String> lines = [];

      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          lines.add(line.text);
        }
      }

      final parsed = CardTextParser.parse(lines);

      if (mounted) {
        setState(() {
          _liveOcrText = lines.isNotEmpty ? lines.take(3).join(' | ') : '';
        });
      }

      if (parsed.isValid) {
        final lockTriggered = _lockDetector.processFrame(parsed);

        if (lockTriggered && parsed.key != _lastScannedKey) {
          await _handleLock(parsed);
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

  Future<void> _handleLock(CardTextParserResult parsed) async {
    _isLocked = true;
    _lastScannedKey = parsed.key;

    HapticFeedback.mediumImpact();

    if (mounted) {
      setState(() => _isBorderGreen = true);
    }

    await Future.delayed(const Duration(milliseconds: 120));

    if (mounted) {
      setState(() => _isBorderGreen = false);
    }

    await _stopStream();

    final cardName = parsed.name;
    final collectorNo = parsed.collectorNumber;

    List<dynamic> results = [];
    Map<String, dynamic>? selectedCard;

    final searchQuery = cardName ?? collectorNo ?? '';
    if (searchQuery.isNotEmpty) {
      final cacheKey = '$cardName|$collectorNo';
      if (_lookupCache.containsKey(cacheKey)) {
        final cached = _lookupCache[cacheKey];
        if (cached is Map<String, dynamic>) {
          selectedCard = cached;
        } else if (cached is List) {
          results = cached;
        }
      } else {
        results = await _tcgClient.searchCards(searchQuery);
        if (results.isNotEmpty) {
          if (collectorNo != null) {
            final exactMatch = results.firstWhere(
              (c) => c['localId']?.toString().toLowerCase() == collectorNo.toLowerCase(),
              orElse: () => null,
            );
            if (exactMatch != null) {
              selectedCard = exactMatch as Map<String, dynamic>;
              _lookupCache[cacheKey] = selectedCard;
            } else {
              _lookupCache[cacheKey] = results;
            }
          } else {
            _lookupCache[cacheKey] = results;
          }
        }
      }
    }

    if (!mounted) return;

    if (selectedCard != null) {
      await _openConfirmSheet(selectedCard);
    } else if (results.isNotEmpty) {
      if (results.length == 1) {
        await _openConfirmSheet(results.first as Map<String, dynamic>);
      } else {
        await _showPickListModal(results);
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No match found for "$searchQuery". Try manual search.'),
          backgroundColor: const Color(0xFFE53935),
        ),
      );
      await _restartAfterCooldown();
    }
  }

  Future<void> _showPickListModal(List<dynamic> cards) async {
    final chosen = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: const Color(0xFF17171A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: Color(0xFF2A2A30), width: 2.0),
      ),
      builder: (ctx) {
        return Container(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Multiple Matches Found',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.builder(
                  itemCount: cards.length,
                  itemBuilder: (ctx, idx) {
                    final item = cards[idx] as Map<String, dynamic>;
                    final name = item['name'] ?? 'Unknown';
                    final localId = item['localId'] ?? '';
                    final imageUrl = item['image'];
                    return ListTile(
                      leading: imageUrl != null
                          ? Image.network('$imageUrl/low.webp', width: 40, errorBuilder: (c, e, s) => const Icon(Icons.style, color: Colors.white54))
                          : const Icon(Icons.style, color: Colors.white54),
                      title: Text(name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      subtitle: Text('No. $localId', style: const TextStyle(color: Colors.white70)),
                      onTap: () => Navigator.pop(ctx, item),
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
      await _openConfirmSheet(chosen);
    } else {
      await _restartAfterCooldown();
    }
  }

  Future<void> _openConfirmSheet(Map<String, dynamic> cardData) async {
    final cardId = cardData['id'] ?? 'unknown';
    final cardDetail = await _tcgClient.getCardDetail(cardId) ?? cardData;

    if (!mounted) return;

    String selectedVariant = 'Normal';
    final rawImageUrl = cardDetail['image'] ?? cardData['image'];

    final result = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: const Color(0xFF17171A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: Color(0xFF2A2A30), width: 2.0),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            final currentPrice = _extractPrice(cardDetail, selectedVariant);
            final firstDex = (cardDetail['dexId'] as List?)?.first as int?;

            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(sheetCtx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          cardDetail['name'] ?? cardData['name'] ?? 'Unknown Card',
                          style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10201A),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFF7CFFB2), width: 1.0),
                        ),
                        child: Text(
                          firstDex != null ? 'No. ${firstDex.toString().padLeft(3, '0')}' : 'No. ---',
                          style: const TextStyle(
                            color: Color(0xFF7CFFB2),
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  if (rawImageUrl != null)
                    Stack(
                      children: [
                        Container(
                          height: 180,
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: const Color(0xFF0E0E10),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: selectedVariant == 'Holofoil'
                                  ? const Color(0xFFFFD700)
                                  : selectedVariant == 'Reverse Holo'
                                      ? const Color(0xFF00E5FF)
                                      : const Color(0xFF2A2A30),
                              width: 2.0,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.network(
                              '$rawImageUrl/high.webp',
                              fit: BoxFit.contain,
                              errorBuilder: (ctx, err, stack) => Image.network(
                                '$rawImageUrl/high.png',
                                fit: BoxFit.contain,
                                errorBuilder: (c, e, s) => const Center(
                                  child: Icon(Icons.broken_image, color: Colors.white38, size: 40),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 8,
                          right: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: selectedVariant == 'Holofoil'
                                  ? const Color(0xFFFFD700).withValues(alpha: 0.9)
                                  : selectedVariant == 'Reverse Holo'
                                      ? const Color(0xFF00E5FF).withValues(alpha: 0.9)
                                      : const Color(0xFF2196F3).withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              selectedVariant.toUpperCase(),
                              style: TextStyle(
                                color: selectedVariant == 'Normal' ? Colors.white : Colors.black,
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 12),

                  Row(
                    children: ['Normal', 'Reverse Holo', 'Holofoil'].map((v) {
                      final isSelected = selectedVariant == v;
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4.0),
                          child: _ScaleButton(
                            onTap: () => setSheetState(() => selectedVariant = v),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 44),
                              decoration: BoxDecoration(
                                color: isSelected ? const Color(0xFF2196F3) : const Color(0xFF17171A),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isSelected ? Colors.white : Colors.white24,
                                  width: isSelected ? 1.5 : 1.0,
                                ),
                              ),
                              child: Center(
                                child: Text(
                                  v,
                                  style: TextStyle(
                                    color: isSelected ? Colors.white : Colors.white70,
                                    fontSize: 12,
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),

                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0E0E10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF2A2A30), width: 1.0),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Market Price:', style: TextStyle(color: Colors.white70, fontSize: 13)),
                        Text(
                          currentPrice != null ? '\$${currentPrice.toStringAsFixed(2)}' : 'N/A',
                          style: const TextStyle(
                            color: Color(0xFF7CFFB2),
                            fontFamily: 'monospace',
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  Row(
                    children: [
                      Expanded(
                        child: _ScaleButton(
                          onTap: () => Navigator.pop(sheetCtx, false),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48),
                            decoration: BoxDecoration(
                              color: const Color(0xFF17171A),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.white24, width: 1.5),
                            ),
                            child: const Center(
                              child: Text('Rescan', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _ScaleButton(
                          onTap: () async {
                            if (rawImageUrl == null) {
                              ScaffoldMessenger.of(sheetCtx).showSnackBar(
                                const SnackBar(content: Text('Cannot save: missing card image.')),
                              );
                              return;
                            }

                            final localRelPath = await _downloadOfficialImage(cardId, rawImageUrl);
                            if (localRelPath == null) {
                              if (sheetCtx.mounted) {
                                ScaffoldMessenger.of(sheetCtx).showSnackBar(
                                  const SnackBar(content: Text('Image download failed. Save aborted.')),
                                );
                              }
                              return;
                            }

                            final firstDex = (cardDetail['dexId'] as List?)?.first as int?;

                            final item = CardItem(
                              cardId: cardId,
                              name: cardDetail['name'] ?? cardData['name'] ?? 'Unknown',
                              setName: cardDetail['set']?['name'] ?? cardData['set']?['name'],
                              collectorNumber: cardDetail['localId'] ?? cardData['localId'],
                              dexId: firstDex,
                              variant: selectedVariant,
                              localImagePath: localRelPath,
                              priceUsd: currentPrice,
                              scannedAt: DateTime.now().millisecondsSinceEpoch,
                            );

                            await DatabaseHelper.instance.insertOrUpdateCard(item);

                            if (sheetCtx.mounted) {
                              Navigator.pop(sheetCtx, true);
                            }
                          },
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2196F3),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.white, width: 1.5),
                            ),
                            child: const Center(
                              child: Text('Save to Pokédex', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (result == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Saved to Pokédex!'), backgroundColor: Color(0xFF4CAF50)),
      );
    }

    await _restartAfterCooldown();
  }

  double? _extractPrice(Map<String, dynamic> cardData, String variant) {
    try {
      final tcgplayer = cardData['tcgplayer'];
      if (tcgplayer != null && tcgplayer['prices'] != null) {
        final prices = tcgplayer['prices'] as Map<String, dynamic>;
        final variantKey = variant.toLowerCase().replaceAll(' ', '');
        for (final key in prices.keys) {
          if (key.toLowerCase().replaceAll(' ', '') == variantKey) {
            final pMap = prices[key] as Map<String, dynamic>?;
            if (pMap != null) {
              final market = pMap['market'] ?? pMap['mid'] ?? pMap['low'];
              if (market != null) return (market as num).toDouble();
            }
          }
        }
        for (final pMap in prices.values) {
          if (pMap is Map<String, dynamic>) {
            final market = pMap['market'] ?? pMap['mid'] ?? pMap['low'];
            if (market != null) return (market as num).toDouble();
          }
        }
      }
      final cardmarket = cardData['cardmarket'];
      if (cardmarket != null && cardmarket['prices'] != null) {
        final prices = cardmarket['prices'] as Map<String, dynamic>;
        final avg = prices['averageSellPrice'] ?? prices['trendPrice'] ?? prices['lowPrice'];
        if (avg != null) return (avg as num).toDouble();
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _downloadOfficialImage(String cardId, String imageUrl) async {
    try {
      final cleanUrl = imageUrl.endsWith('/') ? imageUrl.substring(0, imageUrl.length - 1) : imageUrl;

      final webpUrl = '$cleanUrl/high.webp';
      var response = await http.get(Uri.parse(webpUrl)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final docDir = await getApplicationDocumentsDirectory();
        final relPath = 'cards/$cardId.webp';
        final file = File('${docDir.path}/$relPath');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(response.bodyBytes);
        return relPath;
      }

      final pngUrl = '$cleanUrl/high.png';
      response = await http.get(Uri.parse(pngUrl)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final docDir = await getApplicationDocumentsDirectory();
        final relPath = 'cards/$cardId.png';
        final file = File('${docDir.path}/$relPath');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(response.bodyBytes);
        return relPath;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _restartAfterCooldown() async {
    await Future.delayed(const Duration(milliseconds: 1500));
    _lockDetector.reset();
    _isLocked = false;
    _resetNotRecognizedTimer();
    if (mounted) {
      await _startStream();
    }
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
                  if (mounted) {
                    if (results.isNotEmpty) {
                      _showPickListModal(results);
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('No results for "$query"')),
                      );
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
    _notRecognizedTimer?.cancel();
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
                  'Cardex requires camera access to automatically scan Pokémon cards.',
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

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          CameraPreview(_controller!),

          Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 260,
              height: 380,
              decoration: BoxDecoration(
                border: Border.all(
                  color: _isBorderGreen ? const Color(0xFF4CAF50) : const Color(0xFF2196F3),
                  width: _isBorderGreen ? 4.0 : 2.5,
                ),
                borderRadius: BorderRadius.circular(16),
                color: Colors.black.withValues(alpha: 0.05),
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
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF17171A).withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFF2A2A30), width: 1.5),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: _isLocked ? const Color(0xFF4CAF50) : const Color(0xFF2196F3),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _isLocked ? 'Card found' : 'Looking for a card…',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    if (_liveOcrText.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, left: 4),
                        child: Text(
                          'OCR: $_liveOcrText',
                          style: const TextStyle(color: Color(0xFF7CFFB2), fontSize: 11, fontFamily: 'monospace'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),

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
          ),

          Positioned(
            bottom: 30,
            left: 0,
            right: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_showNotRecognized)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF17171A).withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFFEB3B), width: 1.5),
                    ),
                    child: const Text(
                      'Not recognized? Try manual search below.',
                      style: TextStyle(color: Color(0xFFFFEB3B), fontSize: 12, fontWeight: FontWeight.bold),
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
