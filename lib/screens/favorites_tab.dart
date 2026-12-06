import 'dart:async';

import 'package:flutter/material.dart';

import '../api/emt_api.dart';
import '../models.dart';
import '../services/favorites_store.dart';
import '../theme.dart';
import 'home_screen.dart';
import 'widgets.dart';

class FavoritesTab extends StatefulWidget {
  /// true mientras la pestaña está visible: solo entonces se consulta.
  final bool active;
  const FavoritesTab({super.key, this.active = false});

  @override
  State<FavoritesTab> createState() => _FavoritesTabState();
}

class _FavoritesTabState extends State<FavoritesTab> with WidgetsBindingObserver {
  /// Próximas llegadas de cada favorita (id de parada → datos).
  final Map<String, StopArrivals> _live = {};
  Timer? _poll;
  Timer? _tick;
  bool _fetching = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FavoritesStore.instance.addListener(_onFavsChanged);
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(FavoritesTab old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _start();
    if (!widget.active && old.active) _stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.active) return;
    if (state == AppLifecycleState.resumed) {
      _start();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FavoritesStore.instance.removeListener(_onFavsChanged);
    _stop();
    super.dispose();
  }

  void _onFavsChanged() {
    if (widget.active) _refresh();
  }

  void _start() {
    _stop();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _refresh());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _live.isNotEmpty) setState(() {});
    });
  }

  void _stop() {
    _poll?.cancel();
    _tick?.cancel();
    _poll = null;
    _tick = null;
  }

  /// Consulta todas las favoritas a la vez (en paralelo).
  Future<void> _refresh() async {
    if (_fetching) return;
    _fetching = true;
    try {
      final favs = FavoritesStore.instance.items.take(10).toList();
      await Future.wait(favs.map((f) async {
        try {
          final d = await EmtApi.instance.arrivals(f.id);
          _live[f.id] = d;
        } catch (_) {/* si una falla, las demás siguen */}
      }));
      if (mounted) setState(() {});
    } finally {
      _fetching = false;
    }
  }

  /// Texto del próximo bus de una favorita, con cuenta atrás en vivo.
  ({String line, String text, bool soon})? _next(String stopId) {
    final d = _live[stopId];
    if (d == null || d.arrivals.isEmpty) return null;
    final a = d.arrivals.first;
    if (a.isFar) return (line: a.line, text: '+20 min', soon: false);
    final left = a.seconds - DateTime.now().difference(d.fetchedAt).inSeconds;
    final secs = left < 0 ? 0 : left;
    return (
      line: a.line,
      text: secs < 60 ? 'llegando' : '${(secs / 60).floor()} min',
      soon: secs < 180,
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = FavoritesStore.instance;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final items = store.items;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Expanded(child: BigTitle('Paradas\nfavoritas', size: 34)),
                  if (items.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: Rosa.oscuro,
                        borderRadius: BorderRadius.circular(30),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.favorite_rounded, color: Rosa.claro, size: 16),
                        const SizedBox(width: 6),
                        Text('${items.length}',
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 16)),
                      ]),
                    ),
                ],
              ),
            ),
            Expanded(
              child: items.isEmpty
                  ? const EmptyState(
                      icon: Icons.favorite_border_rounded,
                      title: 'Sin paradas favoritas',
                      subtitle: 'Abra una parada y pulse el icono del corazón para guardarla aquí.',
                    )
                  : ReorderableListView.builder(
                      padding: const EdgeInsets.only(top: 4, bottom: 110),
                      itemCount: items.length,
                      onReorder: store.reorder,
                      buildDefaultDragHandles: false,
                      proxyDecorator: (child, _, __) =>
                          Material(color: Colors.transparent, child: child),
                      itemBuilder: (context, i) {
                        final s = items[i];
                        return Dismissible(
                          key: ValueKey(s.id),
                          direction: DismissDirection.endToStart,
                          background: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                            decoration: BoxDecoration(
                              color: Rosa.oscuro,
                              borderRadius: BorderRadius.circular(Rosa.radio),
                            ),
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 26),
                            child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
                          ),
                          onDismissed: (_) => store.toggle(s),
                          child: PinkCard(
                            color: Colors.white,
                            onTap: () => openStop(context, s),
                            child: Row(children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(s.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600, fontSize: 15.5)),
                                    Text('Parada ${s.id}',
                                        style: TextStyle(
                                            fontSize: 12.5,
                                            color: Rosa.texto.withValues(alpha: 0.55))),
                                    if (_next(s.id) case final n?) ...[
                                      const SizedBox(height: 10),
                                      Row(children: [
                                        const LiveDot(),
                                        const SizedBox(width: 8),
                                        LineBadge(n.line, height: 24, highlight: n.soon),
                                        const SizedBox(width: 8),
                                        Text('Próximo: ${n.text}',
                                            style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                color: n.soon ? Rosa.principal : Rosa.texto)),
                                      ]),
                                    ] else if (s.lines.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      LineChips(s.lines, max: 7),
                                    ],
                                  ],
                                ),
                              ),
                              ReorderableDragStartListener(
                                index: i,
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Icon(Icons.drag_indicator_rounded,
                                      color: Rosa.texto.withValues(alpha: 0.3)),
                                ),
                              ),
                              const CircleButton(
                                icon: Icons.arrow_forward_rounded,
                                background: Rosa.oscuro,
                                foreground: Colors.white,
                                size: 42,
                              ),
                            ]),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}
