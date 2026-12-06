// Notificaciones push de la versión web (las usa lib/services/web_push_web.dart).
(function () {
  function b64ToBytes(b64) {
    const pad = '='.repeat((4 - (b64.length % 4)) % 4);
    const s = atob((b64 + pad).replace(/-/g, '+').replace(/_/g, '/'));
    const out = new Uint8Array(s.length);
    for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
    return out;
  }

  window.busPushSupported = function () {
    return 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window;
  };

  window.busPushStandalone = function () {
    return window.navigator.standalone === true ||
      window.matchMedia('(display-mode: standalone)').matches;
  };

  window.busPushIsIOS = function () {
    return /iPad|iPhone|iPod/.test(navigator.userAgent) ||
      (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  };

  window.busPushRequest = function () {
    if (!window.busPushSupported()) return Promise.resolve('unsupported');
    if (Notification.permission === 'granted') return Promise.resolve('granted');
    return Notification.requestPermission().then(function (p) { return String(p); });
  };

  window.busPushSubscribe = async function (vapidKey) {
    const reg = await navigator.serviceWorker.register('push_sw.js', { scope: './' });
    await navigator.serviceWorker.ready;
    let sub = await reg.pushManager.getSubscription();
    if (!sub) {
      sub = await reg.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey: b64ToBytes(vapidKey),
      });
    }
    return JSON.stringify(sub);
  };

  // Registramos el service worker al abrir, para que esté listo.
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register('push_sw.js', { scope: './' }).catch(function () {});
  }
})();
