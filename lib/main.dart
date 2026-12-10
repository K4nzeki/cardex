import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'features/pokedex/pokedex_screen.dart';
import 'features/scanner/scanner_screen.dart';
import 'features/settings/settings_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const CardexApp());
}

class CardexApp extends StatelessWidget {
  const CardexApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Cardex',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0E0E10),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF2196F3),
          surface: Color(0xFF17171A),
        ),
      ),
      home: const MainShell(),
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  static void navigateToTab(BuildContext context, int index) {
    final state = context.findAncestorStateOfType<_MainShellState>();
    state?._setTab(index);
  }

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _currentIndex = 0;

  void _setTab(int index) {
    setState(() => _currentIndex = index);
  }

  final List<Widget> _screens = [
    const PokedexScreen(),
    const ScannerScreen(),
    const SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _screens[_currentIndex],
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Color(0xFFE53935), // Pokédex Red Device Body
          border: Border(
            top: BorderSide(color: Color(0xFF0E0E10), width: 2.0),
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 6.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _DeviceNavItem(
                  icon: Icons.collections,
                  label: 'Pokédex',
                  isSelected: _currentIndex == 0,
                  onTap: () => _setTab(0),
                ),
                _DeviceNavItem(
                  icon: Icons.camera_alt,
                  label: 'Scanner',
                  isSelected: _currentIndex == 1,
                  onTap: () => _setTab(1),
                ),
                _DeviceNavItem(
                  icon: Icons.settings,
                  label: 'Settings',
                  isSelected: _currentIndex == 2,
                  onTap: () => _setTab(2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DeviceNavItem extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _DeviceNavItem({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  State<_DeviceNavItem> createState() => _DeviceNavItemState();
}

class _DeviceNavItemState extends State<_DeviceNavItem> {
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
        child: Container(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 80),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: BoxDecoration(
            color: widget.isSelected ? const Color(0xFF2196F3) : const Color(0xFF17171A),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: widget.isSelected ? Colors.white : const Color(0xFF0E0E10),
              width: 1.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 20,
                color: widget.isSelected ? Colors.white : Colors.white70,
              ),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  color: widget.isSelected ? Colors.white : Colors.white70,
                  fontWeight: widget.isSelected ? FontWeight.bold : FontWeight.normal,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
