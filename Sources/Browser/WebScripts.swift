/// JavaScript and HTML used by the browser on the glasses.
enum WebScripts {
    /// Runs in every frame. Reports a large video, and draws it through WebGL with the same
    /// per-channel shift as ChromaShader.metal: colour(pixel - (offset + q * radial)).
    static let video = #"""
    (function () {
      var overlay = null;
      function find() {
        var best = null, area = 0;
        document.querySelectorAll('video').forEach(function (v) {
          var r = v.getBoundingClientRect();
          var seen = r.width >= 480 && r.bottom > 0 && r.top < innerHeight;
          if (seen && !v.ended && v.readyState >= 2 && v.currentTime > 0 && r.width * r.height > area) {
            best = v; area = r.width * r.height;
          }
        });
        return best;
      }
      function remove() {
        if (!overlay) return;
        cancelAnimationFrame(overlay.raf);
        overlay.canvas.remove();
        var gl = overlay.gl, lose = gl && gl.getExtension('WEBGL_lose_context');
        if (lose) lose.loseContext();
        overlay = null;
      }
      function theater(v, on) {
        if (on && !v.__beastStyle) {
          v.__beastStyle = v.getAttribute('style') || ' ';
          v.style.cssText = 'position:fixed!important;left:0!important;top:0!important;width:100vw!important;' +
            'height:100vh!important;max-width:none!important;max-height:none!important;margin:0!important;' +
            'object-fit:contain!important;background:#000!important;z-index:2147483645!important';
        } else if (!on && v.__beastStyle) {
          v.setAttribute('style', v.__beastStyle);
          v.__beastStyle = null;
        }
      }
      function build(v) {
        var canvas = document.createElement('canvas');
        canvas.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483646;margin:0;padding:0';
        var gl = canvas.getContext('webgl', { antialias: false, alpha: false });
        if (!gl) return null;
        function shader(type, source) {
          var s = gl.createShader(type); gl.shaderSource(s, source); gl.compileShader(s); return s;
        }
        var program = gl.createProgram();
        gl.attachShader(program, shader(gl.VERTEX_SHADER,
          'attribute vec2 p;varying vec2 v;void main(){v=vec2((p.x+1.0)/2.0,(1.0-p.y)/2.0);gl_Position=vec4(p,0.0,1.0);}'));
        gl.attachShader(program, shader(gl.FRAGMENT_SHADER,
          'precision highp float;varying vec2 v;uniform sampler2D t;uniform vec2 size,origin,screen;uniform vec3 red,blue;' +
          'vec3 at(vec2 px){return texture2D(t,px/size).rgb;}' +
          'void main(){vec2 px=v*size;vec2 q=(origin+px-screen*0.5)/(screen.x*0.5);' +
          'gl_FragColor=vec4(at(px-(red.xy+q*red.z)).r,at(px).g,at(px-(blue.xy+q*blue.z)).b,1.0);}'));
        gl.linkProgram(program);
        if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return null;
        gl.useProgram(program);
        gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
        var p = gl.getAttribLocation(program, 'p');
        gl.enableVertexAttribArray(p);
        gl.vertexAttribPointer(p, 2, gl.FLOAT, false, 0, 0);
        gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
        [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER].forEach(function (n) { gl.texParameteri(gl.TEXTURE_2D, n, gl.LINEAR); });
        [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T].forEach(function (n) { gl.texParameteri(gl.TEXTURE_2D, n, gl.CLAMP_TO_EDGE); });
        document.documentElement.appendChild(canvas);
        // The picture is composed at its on-screen size first, so the shift is in glasses pixels.
        var flat = document.createElement('canvas');
        var at = {};
        ['size', 'origin', 'screen', 'red', 'blue'].forEach(function (n) { at[n] = gl.getUniformLocation(program, n); });
        return { video: v, canvas: canvas, flat: flat, gl: gl, at: at, raf: 0, cfg: null };
      }
      function draw() {
        var o = overlay;
        if (!o) return;
        var v = o.video, c = o.cfg, r = v.getBoundingClientRect();
        // Glasses pixels per CSS pixel, measured in the main page.
        var k = window === window.top ? c.cw / window.innerWidth : c.k;
        var w = Math.max(1, Math.round(r.width * k)), h = Math.max(1, Math.round(r.height * k));
        if (o.canvas.width !== w || o.canvas.height !== h) {
          o.canvas.width = o.flat.width = w; o.canvas.height = o.flat.height = h;
        }
        var s = o.canvas.style;
        s.left = r.left + 'px'; s.top = r.top + 'px'; s.width = r.width + 'px'; s.height = r.height + 'px';
        var scale = Math.min(w / (v.videoWidth || w), h / (v.videoHeight || h));
        var dw = (v.videoWidth || w) * scale, dh = (v.videoHeight || h) * scale;
        var flat = o.flat.getContext('2d');
        flat.fillStyle = '#000'; flat.fillRect(0, 0, w, h);
        try {
          flat.drawImage(v, (w - dw) / 2, (h - dh) / 2, dw, dh);
          var gl = o.gl;
          gl.viewport(0, 0, w, h);
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, o.flat);
          gl.uniform2f(o.at.size, w, h);
          gl.uniform2f(o.at.origin, r.left * k, c.top + r.top * k);
          gl.uniform2f(o.at.screen, c.cw, c.ch);
          gl.uniform3fv(o.at.red, c.red);
          gl.uniform3fv(o.at.blue, c.blue);
          gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        } catch (e) {
          // Cross-origin video may not be read: leave it as it is, uncorrected.
          v.__beastBlocked = true; remove(); return;
        }
        o.raf = requestAnimationFrame(draw);
      }
      var theatred = null;
      function tick() {
        var v = find();
        window.webkit.messageHandlers.beast.postMessage({ video: !!v, blocked: !!(v && v.__beastBlocked) })
          .then(function (c) {
            if (theatred && theatred !== v) theater(theatred, false);
            if (!v || !c) { remove(); return; }
            theatred = v;
            theater(v, c.cinema);
            if (!c.correct || v.__beastBlocked) { remove(); return; }
            if (overlay && overlay.video !== v) remove();
            var fresh = !overlay;
            if (fresh) overlay = build(v);
            if (!overlay) return;
            overlay.cfg = c;
            if (fresh) draw();
          });
      }
      setInterval(tick, 400);

      // Clicks and player commands. The app calls the main frame, which passes them into
      // embedded frames (most video players), where scripts of the outer page cannot reach.
      var TOKEN = '__TOKEN__';
      function hit(x, y) {
        var e = document.elementFromPoint(x, y);
        while (e && e.shadowRoot) {
          var inner = e.shadowRoot.elementFromPoint(x, y);
          if (!inner || inner === e) break;
          e = inner;
        }
        return e;
      }
      function pass(frame, message) {
        if (frame.contentWindow) frame.contentWindow.postMessage({ beast: TOKEN, message: message }, '*');
      }
      function videoAt(x, y) {
        return Array.prototype.find.call(document.querySelectorAll('video'), function (v) {
          var r = v.getBoundingClientRect();
          // Only the middle of the picture: the edges hold the player's own controls.
          return Math.abs(x - r.left - r.width / 2) < r.width / 4 && Math.abs(y - r.top - r.height / 2) < r.height / 4;
        });
      }
      function click(x, y) {
        var e = hit(x, y);
        if (!e) return false;
        if (e.tagName === 'IFRAME') {
          var r = e.getBoundingClientRect();
          pass(e, { kind: 'click', x: x - r.left - e.clientLeft, y: y - r.top - e.clientTop });
          return false;
        }
        var video = videoAt(x, y), wasPaused = video && video.paused;
        ['pointerdown', 'mousedown', 'pointerup', 'mouseup'].forEach(function (t) {
          e.dispatchEvent(new (t.indexOf('pointer') === 0 ? PointerEvent : MouseEvent)(t,
            { bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y, view: window }));
        });
        var field = e.closest('input,textarea,[contenteditable]');
        if (field) {
          field.focus(); field.click();
          return !/^(button|submit|checkbox|radio|range)$/.test(field.type);
        }
        if (e.click) e.click(); else e.dispatchEvent(new MouseEvent('click', { bubbles: true, composed: true }));
        // Some players only react to real touches: start the video if the click did not.
        if (wasPaused) setTimeout(function () { if (video.paused) video.play(); }, 350);
        return false;
      }
      function control(command) {
        var best = null, area = 0;
        document.querySelectorAll('video').forEach(function (v) {
          var r = v.getBoundingClientRect();
          if (r.width * r.height > area) { best = v; area = r.width * r.height; }
        });
        if (best) {
          if (command === 'toggle') { if (best.paused) best.play(); else best.pause(); }
          if (command === 'back') best.currentTime -= 10;
          if (command === 'ahead') best.currentTime += 10;
        }
        document.querySelectorAll('iframe').forEach(function (f) { pass(f, { kind: 'video', command: command }); });
      }
      window.addEventListener('message', function (event) {
        var data = event.data;
        if (!event.isTrusted || event.source !== window.parent || window === window.top) return;
        if (!data || data.beast !== TOKEN) return;
        event.stopImmediatePropagation();
        if (data.message.kind === 'click') click(data.message.x, data.message.y);
        if (data.message.kind === 'video') control(data.message.command);
      }, true);
      window.__beastClick = click;
      window.__beastVideo = control;
    })();
    """#

    static let home = #"""
    <!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1"><title>Beast</title>
    <style>
    body{margin:0;background:#07090f;color:#fff;font-family:-apple-system,sans-serif;text-align:center}
    #clock{font-size:64px;font-weight:200;margin-top:5vh}
    #date{color:#8b93a7;margin-bottom:5vh}
    .grid{display:grid;grid-template-columns:repeat(3,200px);gap:22px;justify-content:center}
    a{display:block;padding:34px 0;border-radius:22px;background:#161b28;color:#fff;text-decoration:none;font-size:22px;border:2px solid #222a3d}
    a:hover{border-color:#5b8cff;background:#1d2538}
    </style></head><body>
    <div id="clock"></div><div id="date"></div>
    <div class="grid">
    <a href="https://www.youtube.com/">YouTube</a>
    <a href="https://www.google.com/">Google</a>
    <a href="https://duckduckgo.com/">DuckDuckGo</a>
    <a href="https://ar.wikipedia.org/">ويكيبيديا</a>
    <a href="https://vimeo.com/watch">Vimeo</a>
    <a href="https://www.twitch.tv/">Twitch</a>
    </div>
    <script>
    function t(){var d=new Date();clock.textContent=d.toLocaleTimeString('en-GB',{hour:'2-digit',minute:'2-digit'});
    date.textContent=d.toLocaleDateString('ar',{weekday:'long',day:'numeric',month:'long'})}
    t();setInterval(t,5000)
    </script></body></html>
    """#
}
