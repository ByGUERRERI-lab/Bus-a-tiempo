import 'package:flutter/material.dart';

import '../models.dart';
import '../services/arrival_watcher.dart';
import '../services/recents_store.dart';
import '../theme.dart';
import 'favorites_tab.dart';
import 'home_shortcuts.dart';
import 'nearby_tab.dart';
import 'planner_tab.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'stop_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    ArrivalWatcher.instance.lastAlert.addListener(_onAlert);
    plannerRequest.addListener(_onPlannerRequest);
  }

  /// "Ir a casa" / "Ir a la universidad": abre la pestaña Cómo llegar.
  void _onPlannerRequest() {
    if (plannerRequest.value != null && mounted) setState(() => _index = 1);
  }

  @override
  void dispose() {
    ArrivalWatcher.instance.lastAlert.removeListener(_onAlert);
    plannerRequest.removeListener(_onPlannerRequest);
    super.dispose();
  }

  /// Si la app está abierta cuando llega el aviso, también se muestra aquí.
  void _onAlert() {
    final msg = ArrivalWatcher.instance.lastAlert.value;
    if (msg == null || !mounted) return;
    final parts = msg.split('\n');
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.notifications_active_rounded,
            color: Rosa.principal, size: 36),
        title: Text(parts.first),
        content: Text(parts.length > 1 ? parts[1] : ''),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Rosa.principal),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
    ArrivalWatcher.instance.lastAlert.value = null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Rosa.fondo,
      extendBody: true,
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _index,
          children: [
            NearbyTab(onOpenSettings: () => setState(() => _index = 3)),
            const PlannerTab(),
            FavoritesTab(active: _index == 2),
            const SettingsScreen(),
          ],
        ),
      ),
      bottomNavigationBar: _FloatingNav(
        index: _index,
        onTap: (i) => setState(() => _index = i),
      ),
    );
  }
}

/// Barra de abajo: botones redondos, el activo en rosa.
class _FloatingNav extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;
  const _FloatingNav({required this.index, required this.onTap});

  static const _items = [
    (Icons.near_me_rounded, 'Cerca'),
    (Icons.alt_route_rounded, 'Cómo llegar'),
    (Icons.favorite_rounded, 'Favoritas'),
    (Icons.tune_rounded, 'Ajustes'),
  ];

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 14, top: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < _items.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: Tooltip(
                    message: _items[i].$2,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        color: i == index ? Rosa.principal : Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: (i == index ? Rosa.principal : Rosa.oscuro)
                                .withValues(alpha: i == index ? 0.30 : 0.07),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => onTap(i),
                          child: Icon(_items[i].$1,
                              color: i == index ? Colors.white : Rosa.oscuro, size: 23),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
}

void openStop(BuildContext context, BusStop stop) {
  RecentsStore.instance.add(stop);
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => StopScreen(initialStop: stop)),
  );
}

void openSearch(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => const SearchScreen()),
  );
}
