import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

Future<String?> showGallonQrScanner(BuildContext context) => showDialog<String>(
  context: context,
  barrierDismissible: true,
  builder: (_) => const GallonQrScannerDialog(),
);

class GallonQrScannerDialog extends StatefulWidget {
  const GallonQrScannerDialog({super.key});

  @override
  State<GallonQrScannerDialog> createState() => _GallonQrScannerDialogState();
}

class _GallonQrScannerDialogState extends State<GallonQrScannerDialog> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );
  bool _detected = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_detected) return;
    final raw = capture.barcodes.firstOrNull?.rawValue;
    if (raw == null || raw.isEmpty) return;
    _detected = true;
    Navigator.of(context).pop(raw);
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: EdgeInsets.zero,
    backgroundColor: Colors.black,
    shape: const RoundedRectangleBorder(),
    child: SizedBox.expand(
      child: Stack(
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          CustomPaint(size: Size.infinite, painter: _ScanOverlayPainter()),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFF0EF0A0), width: 2.5),
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          Center(
            child: SizedBox(
              width: 240,
              height: 240,
              child: Stack(
                children: [
                  _corner(left: true, top: true),
                  _corner(left: false, top: true),
                  _corner(left: true, top: false),
                  _corner(left: false, top: false),
                ],
              ),
            ),
          ),
          Positioned(
            top: 70,
            left: 0,
            right: 0,
            child: Column(
              children: [
                const Text(
                  'Scan Gallon QR Code',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Point the camera at the QR code on the gallon',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            bottom: 50,
            left: 0,
            right: 0,
            child: Center(
              child: OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.15),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.4)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 32,
                    vertical: 14,
                  ),
                  shape: const StadiumBorder(),
                ),
                child: const Text('Cancel'),
              ),
            ),
          ),
          Positioned(
            top: 20,
            right: 20,
            child: IconButton(
              onPressed: _controller.toggleTorch,
              icon: const Icon(
                Icons.flashlight_on_outlined,
                color: Colors.white,
                size: 26,
              ),
              tooltip: 'Toggle Flash',
            ),
          ),
        ],
      ),
    ),
  );

  Widget _corner({required bool left, required bool top}) => Positioned(
    left: left ? 0 : null,
    right: left ? null : 0,
    top: top ? 0 : null,
    bottom: top ? null : 0,
    child: Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        border: Border(
          left: left
              ? const BorderSide(color: Color(0xFF0EF0A0), width: 3)
              : BorderSide.none,
          right: left
              ? BorderSide.none
              : const BorderSide(color: Color(0xFF0EF0A0), width: 3),
          top: top
              ? const BorderSide(color: Color(0xFF0EF0A0), width: 3)
              : BorderSide.none,
          bottom: top
              ? BorderSide.none
              : const BorderSide(color: Color(0xFF0EF0A0), width: 3),
        ),
      ),
    ),
  );
}

class _ScanOverlayPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black.withValues(alpha: 0.55);
    final cx = size.width / 2;
    final cy = size.height / 2;
    const halfWidth = 120.0;
    const halfHeight = 120.0;
    canvas.drawRect(Rect.fromLTRB(0, 0, size.width, cy - halfHeight), paint);
    canvas.drawRect(
      Rect.fromLTRB(0, cy + halfHeight, size.width, size.height),
      paint,
    );
    canvas.drawRect(
      Rect.fromLTRB(0, cy - halfHeight, cx - halfWidth, cy + halfHeight),
      paint,
    );
    canvas.drawRect(
      Rect.fromLTRB(
        cx + halfWidth,
        cy - halfHeight,
        size.width,
        cy + halfHeight,
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
