import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../theme.dart';

/// Abre la web de MobilityLabs DENTRO de la app para crear la cuenta
/// sin tener que salir al navegador.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  static final _url = Uri.parse('https://mobilitylabs.emtmadrid.es/');

  late final WebViewController _web;
  int _progress = 0;

  @override
  void dispose() {
    // Al salir de esta pantalla se cierra la sesión de MobilityLabs:
    // se borran cookies, caché y datos guardados de la web, para que
    // nadie que coja el móvil pueda volver a entrar en la cuenta.
    WebViewCookieManager().clearCookies();
    _web.clearCache();
    _web.clearLocalStorage();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // Empezamos siempre sin sesión iniciada.
    WebViewCookieManager().clearCookies();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (p) => setState(() => _progress = p),
      ))
      ..loadRequest(_url);
  }

  Future<bool> _goBackInWeb() async {
    if (await _web.canGoBack()) {
      await _web.goBack();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // El botón "atrás" del móvil navega dentro de la web primero.
        if (!await _goBackInWeb() && context.mounted) {
          Navigator.of(context).pop(false);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Rosa.principal,
          foregroundColor: Colors.white,
          title: const Text('Crear cuenta EMT'),
          actions: [
            IconButton(
              tooltip: 'Recargar',
              icon: const Icon(Icons.refresh),
              onPressed: () => _web.reload(),
            ),
          ],
          bottom: _progress < 100
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(3),
                  child: LinearProgressIndicator(
                    value: _progress / 100,
                    color: Colors.white,
                    backgroundColor: Rosa.oscuro,
                  ),
                )
              : null,
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              color: Rosa.claro,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: const Text(
                '1. Pulse "Regístrate" en la web.\n'
                '2. Complete sus datos y active la cuenta desde el email recibido.\n'
                '3. Vuelva aquí y pulse "Ya tengo cuenta".',
                style: TextStyle(color: Rosa.oscuro),
              ),
            ),
            Expanded(child: WebViewWidget(controller: _web)),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Rosa.principal),
              onPressed: () => Navigator.of(context).pop(true),
              icon: const Icon(Icons.check),
              label: const Text('Ya tengo cuenta'),
            ),
          ),
        ),
      ),
    );
  }
}
