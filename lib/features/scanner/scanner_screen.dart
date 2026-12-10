import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../data/api/tcgdex_client.dart';
import '../../data/db/database_helper.dart';
import '../../models/card_item.model.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  CameraController? _controller;
  bool _isInitialized = false;
  bool _isProcessing = false;
  final TextRecognizer _textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
  final TCGdexClient _tcgClient = TCGdexClient();

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    final status = await Permission.camera.request();
    if (!status.isGranted) return;

    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) return;

      _controller = CameraController(cameras.first, ResolutionPreset.medium, enableAudio: false);
      await _controller!.initialize();
      if (mounted) {
        setState(() => _isInitialized = true);
      }
    } catch (_) {}
  }

  Future<void> _captureAndOCR() async {
    if (_controller == null || !_controller!.value.isInitialized || _isProcessing) return;

    setState(() => _isProcessing = true);
    try {
      final image = await _controller!.takePicture();
      final inputImage = InputImage.fromFilePath(image.path);
      final recognizedText = await _textRecognizer.processImage(inputImage);

      String? cardName;
      String? collectorNumber;

      final regex = RegExp(r'\b(\d{1,3})\s*/\s*(\d{1,3})\b');

      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          final text = line.text;
          if (collectorNumber == null && regex.hasMatch(text)) {
            collectorNumber = regex.firstMatch(text)?.group(0);
          } else if (cardName == null && !text.toLowerCase().contains('hp') && text.length > 2) {
            cardName = text;
          }
        }
      }

      if (cardName != null) {
        final results = await _tcgClient.searchCards(cardName);
        if (results.isNotEmpty && mounted) {
          final match = results.first;
          _showConfirmSheet(match, image.path);
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No matching card found in TCGdex.')),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not parse card text. Try manual search.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  void _showConfirmSheet(Map<String, dynamic> cardData, String tempImagePath) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF17171A),
      isScrollControlled: true,
      builder: (context) {
        return Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(cardData['name'] ?? 'Unknown Card', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.blue, foregroundColor: Colors.white),
                onPressed: () async {
                  final newItem = CardItem(
                    cardId: cardData['id'] ?? 'unknown',
                    name: cardData['name'] ?? 'Unknown',
                    setName: cardData['set']?['name'],
                    collectorNumber: cardData['localId'],
                    variant: 'Normal',
                    localImagePath: tempImagePath,
                    priceUsd: 1.99,
                    scannedAt: DateTime.now().millisecondsSinceEpoch,
                  );
                  await DatabaseHelper.instance.insertOrUpdateCard(newItem);
                  if (context.mounted) {
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved to Pokédex!')));
                  }
                },
                child: const Text('Save to Pokédex'),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    _textRecognizer.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isInitialized || _controller == null) {
      return const Scaffold(backgroundColor: Colors.black, body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          CameraPreview(_controller!),
          Center(
            child: Container(
              width: 260,
              height: 380,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.blueAccent, width: 2.5),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          if (_isProcessing)
            Container(
              color: Colors.black54,
              child: const Center(child: CircularProgressIndicator()),
            ),
          Positioned(
            bottom: 40,
            left: 0,
            right: 0,
            child: Center(
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
                ),
                onPressed: _isProcessing ? null : _captureAndOCR,
                child: const Text('Capture & Scan', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
