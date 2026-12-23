/* Bridge between the SwiftUI app and the 3D view (ac-models.js). Ship with ac-view.html, three.min.js and ac-models.js.
   App -> page:  ac.init(state), ac.setState(patch), ac.setActive(bool), ac.setLowPower(bool)
   Page -> app:  webkit.messageHandlers.acModel <- { type: 'loaded' | 'ready' | 'unavailable', reason? }
   state = { type: 'portable'|'window'|'wall', on: bool, mode: 0-3, fan: 0-3, swing: bool, display: '70' }
   The view starts PAUSED: nothing is drawn until ac.setActive(true), which the app calls when the popover opens. */
(function () {
  var model = null, last = null, active = false, low = false, failed = false;
  function post(m) { var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.acModel; if (h) h.postMessage(m); }
  function build() {
    if (model) { model.dispose(); model = null; }
    // A disposed WebGL context can't be reused reliably, so each model gets a fresh canvas.
    var old = document.getElementById('ac'), el = old.cloneNode(false); old.parentNode.replaceChild(el, old);
    try { model = window.ACModels.create(el, { type: last.type, lowPower: low }); }
    catch (e) { failed = true; post({ type: 'unavailable', reason: String(e) }); return false; }
    failed = false; apply(last); model.setActive(active); return true;
  }
  function apply(s) {   // setOn goes last: the first call after create() snaps to the state, later calls animate
    if ('display' in s) model.setDisplay(s.display); if ('mode' in s) model.setMode(s.mode); if ('fan' in s) model.setFan(s.fan);
    if ('swing' in s) model.setSwing(s.swing); if ('on' in s) model.setOn(s.on);
  }
  window.ac = {
    init: function (s) { last = Object.assign({ type: 'portable', on: false, mode: 0, fan: 0, swing: false, display: '' }, s); if (build()) post({ type: 'ready' }); },
    setState: function (s) {
      if (!last) return; var swap = 'type' in s && s.type !== last.type; Object.assign(last, s); if (failed) return;
      if (swap) build(); else apply(s);   // another appliance type means another model
    },
    setActive: function (v) { active = !!v; if (model) model.setActive(active); },     // popover opened / closed
    setLowPower: function (v) { low = !!v; if (model) model.setLowPower(low); }        // Low Power Mode or a warm Mac
  };
  // The model reads Reduce Motion once, so build it again when the setting changes.
  var mq = window.matchMedia('(prefers-reduced-motion: reduce)'); if (mq.addEventListener) mq.addEventListener('change', function () { if (last && !failed) build(); });
  post({ type: 'loaded' });
})();
