import 'dart:js_interop';

// Funciones definidas en web/push.js
@JS('busPushSupported')
external JSBoolean _supported();
@JS('busPushStandalone')
external JSBoolean _standalone();
@JS('busPushIsIOS')
external JSBoolean _isIOS();
@JS('busPushRequest')
external JSPromise<JSString> _request();
@JS('busPushSubscribe')
external JSPromise<JSString> _subscribe(JSString key);

bool pushSupported() {
  try {
    return _supported().toDart;
  } catch (_) {
    return false;
  }
}

bool pushStandalone() {
  try {
    return _standalone().toDart;
  } catch (_) {
    return false;
  }
}

bool pushIsIOS() {
  try {
    return _isIOS().toDart;
  } catch (_) {
    return false;
  }
}

Future<String> pushRequestPermission() async {
  try {
    return (await _request().toDart).toDart;
  } catch (_) {
    return 'error';
  }
}

Future<String> pushSubscribe(String vapidKey) async =>
    (await _subscribe(vapidKey.toJS).toDart).toDart;
