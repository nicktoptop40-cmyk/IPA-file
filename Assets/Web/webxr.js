// WebXR para o WKWebView, que não tem um. O app entrega cabeça, mãos e botões por `vrbox.feed`,
// e a página desenha os dois olhos como faria em um headset. A lente é corrigida aqui, como em Lens.metal.
(() => {
  'use strict';
  const config = Object.assign({ stereo: true, scale: 1.8, autoEnter: true }, window.__vrboxConfig);
  const post = message => window.webkit?.messageHandlers?.vrbox?.postMessage(message);

  const pose = (position = [0, 0, 0], orientation = [0, 0, 0, 1]) => ({ position, orientation });
  // fov em graus, na vertical. eye é meia distância entre as lentes, em metros.
  const state = {
    head: pose([0, 1.6, 0]), hands: [null, null], fov: 90, eye: 0.032,
    lens: [{ center: [0.5, 0.5], k1: 0, k2: 0, scale: 1 }, { center: [0.5, 0.5], k1: 0, k2: 0, scale: 1 }],
  };
  window.vrbox = { feed: next => Object.assign(state, next), get presenting() { return !!current; } };

  // No modo tela inteira a página usa os próprios controles de toque.
  if (!config.stereo) {
    Object.defineProperty(navigator, 'xr', { configurable: true, value: undefined });
    return;
  }

  function matrix([x, y, z], [qx, qy, qz, qw]) {
    return new Float32Array([
      1 - 2 * (qy * qy + qz * qz), 2 * (qx * qy + qz * qw), 2 * (qx * qz - qy * qw), 0,
      2 * (qx * qy - qz * qw), 1 - 2 * (qx * qx + qz * qz), 2 * (qy * qz + qx * qw), 0,
      2 * (qx * qz + qy * qw), 2 * (qy * qz - qx * qw), 1 - 2 * (qx * qx + qy * qy), 0,
      x, y, z, 1,
    ]);
  }
  function transform({ position: p, orientation: q }) {
    const m = matrix(p, q);
    return {
      position: { x: p[0], y: p[1], z: p[2], w: 1 }, orientation: { x: q[0], y: q[1], z: q[2], w: q[3] }, matrix: m,
      get inverse() {
        const c = [-q[0], -q[1], -q[2], q[3]], r = matrix([0, 0, 0], c);
        return transform(pose([0, 1, 2].map(i => -(r[i] * p[0] + r[i + 4] * p[1] + r[i + 8] * p[2])), c));
      },
    };
  }
  function projection(fov, aspect, near, far) {
    const f = 1 / Math.tan(fov * Math.PI / 360);
    if (!Number.isFinite(far)) return new Float32Array([f / aspect, 0, 0, 0, 0, f, 0, 0, 0, 0, -1, -1, 0, 0, -2 * near, 0]);
    return new Float32Array([f / aspect, 0, 0, 0, 0, f, 0, 0, 0, 0, (far + near) / (near - far), -1, 0, 0, 2 * far * near / (near - far), 0]);
  }

  // ---- Controles: gatilho, grip, analógico e botões na ordem "xr-standard".
  const button = () => ({ pressed: false, touched: false, value: 0 });
  const sources = ['left', 'right'].map((handedness, index) => {
    const space = { hand: index };
    return {
      handedness, targetRayMode: 'tracked-pointer', targetRaySpace: space, gripSpace: space,
      profiles: ['oculus-touch-v3', 'generic-trigger-squeeze-thumbstick'],
      gamepad: {
        id: '', index: -1, connected: true, mapping: 'xr-standard', axes: [0, 0, 0, 0], buttons: Array.from({ length: 6 }, button),
        hapticActuators: [{ pulse: async (strength, duration) => { post({ type: 'haptic', strength, duration }); return true; } }],
      },
    };
  });
  function readHands() {
    state.hands.forEach((hand, index) => {
      const pad = sources[index].gamepad;
      const values = hand?.buttons ?? [];
      pad.buttons.forEach((target, i) => {
        target.value = values[i] ?? 0;
        target.pressed = target.value > 0.5;
        target.touched = target.value > 0;
      });
      pad.axes[2] = hand?.stick?.[0] ?? 0;
      // No WebXR, empurrar o analógico para a frente é negativo.
      pad.axes[3] = -(hand?.stick?.[1] ?? 0);
    });
  }

  // ---- Imagem: os dois olhos em um buffer próprio e, no fim do quadro, a lente na tela.
  class VRBoxLayer {
    constructor(session, gl, options = {}) {
      this.gl = gl;
      this.antialias = options.antialias !== false;
      this.fixedFoveation = 0;
      this.ignoreDepthValues = true;
      const scale = config.scale * (options.framebufferScaleFactor ?? 1);
      const width = Math.max(innerWidth, innerHeight), height = Math.min(innerWidth, innerHeight);
      this.eyeWidth = Math.round(width * scale / 2);
      this.framebufferWidth = this.eyeWidth * 2;
      this.framebufferHeight = Math.round(height * scale);
      this.track(gl);
      this.build(gl);
    }
    static getNativeFramebufferScaleFactor() { return 1; }
    getViewport(view) {
      return { x: view.eye === 'left' ? 0 : this.eyeWidth, y: 0, width: this.eyeWidth, height: this.framebufferHeight };
    }
    // Perguntar o estado à placa a cada quadro trava o Safari: é mais barato anotar quando ele muda.
    track(gl) {
      const flags = this.flags = new Map([gl.BLEND, gl.CULL_FACE, gl.DEPTH_TEST, gl.SCISSOR_TEST, gl.STENCIL_TEST, gl.SAMPLE_ALPHA_TO_COVERAGE]
        .map(flag => [flag, gl.isEnabled(flag)]));
      const values = this.values = { viewport: [...gl.getParameter(gl.VIEWPORT)], colorMask: [...gl.getParameter(gl.COLOR_WRITEMASK)] };
      this.native = {};
      const wrap = (name, note) => {
        const original = gl[name].bind(gl);
        this.native[name] = original;
        gl[name] = (...args) => { note(args); original(...args); };
      };
      wrap('enable', ([flag]) => { if (flags.has(flag)) flags.set(flag, true); });
      wrap('disable', ([flag]) => { if (flags.has(flag)) flags.set(flag, false); });
      wrap('viewport', args => { values.viewport = args; });
      wrap('colorMask', args => { values.colorMask = args; });
    }
    release() { for (const name in this.native) delete this.gl[name]; }
    build(gl) {
      const before = [gl.getParameter(gl.FRAMEBUFFER_BINDING), gl.getParameter(gl.RENDERBUFFER_BINDING), gl.getParameter(gl.TEXTURE_BINDING_2D)];
      const width = this.framebufferWidth, height = this.framebufferHeight;
      const samples = this.antialias ? Math.min(4, gl.getParameter(gl.MAX_SAMPLES)) : 0;
      const attach = (format, point) => {
        const buffer = gl.createRenderbuffer();
        gl.bindRenderbuffer(gl.RENDERBUFFER, buffer);
        gl.renderbufferStorageMultisample(gl.RENDERBUFFER, samples, format, width, height);
        gl.framebufferRenderbuffer(gl.FRAMEBUFFER, point, gl.RENDERBUFFER, buffer);
      };
      this.framebuffer = gl.createFramebuffer();
      gl.bindFramebuffer(gl.FRAMEBUFFER, this.framebuffer);
      attach(gl.RGBA8, gl.COLOR_ATTACHMENT0);
      attach(gl.DEPTH24_STENCIL8, gl.DEPTH_STENCIL_ATTACHMENT);
      this.texture = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, this.texture);
      gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, width, height);
      for (const [name, value] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR],
        [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, name, value);
      this.resolved = gl.createFramebuffer();
      gl.bindFramebuffer(gl.FRAMEBUFFER, this.resolved);
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, this.texture, 0);
      gl.bindFramebuffer(gl.FRAMEBUFFER, before[0]);
      gl.bindRenderbuffer(gl.RENDERBUFFER, before[1]);
      gl.bindTexture(gl.TEXTURE_2D, before[2]);

      const shader = (type, source) => {
        const value = gl.createShader(type);
        gl.shaderSource(value, source);
        gl.compileShader(value);
        return value;
      };
      const program = this.program = gl.createProgram();
      gl.attachShader(program, shader(gl.VERTEX_SHADER, `#version 300 es
        out vec2 uv;
        void main() {
          vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
          uv = p;
          gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
        }`));
      gl.attachShader(program, shader(gl.FRAGMENT_SHADER, `#version 300 es
        precision highp float;
        in vec2 uv;
        out vec4 color;
        uniform sampler2D eyes;
        uniform vec2 center;
        uniform vec4 lens; // k1, k2, escala, proporção
        uniform vec2 side; // lado do olho, meio pixel
        void main() {
          vec2 stretch = vec2(lens.w, 1.0);
          vec2 point = (uv - center) * stretch;
          float r2 = dot(point, point) * 4.0;
          vec2 source = 0.5 + point * (1.0 + lens.x * r2 + lens.y * r2 * r2) / lens.z / stretch;
          vec2 margin = min(source, 1.0 - source);
          float inside = clamp(min(margin.x, margin.y) * 80.0 + 0.5, 0.0, 1.0);
          float x = clamp(source.x, side.y, 1.0 - side.y);
          color = vec4(texture(eyes, vec2((x + side.x) * 0.5, source.y)).rgb * inside, 1.0);
        }`));
      gl.linkProgram(program);
      if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error('lente: ' + gl.getProgramInfoLog(program));
      this.places = Object.fromEntries(['eyes', 'center', 'lens', 'side'].map(name => [name, gl.getUniformLocation(program, name)]));
      this.vertices = gl.createVertexArray();
    }
    present() {
      const gl = this.gl, { enable, disable, viewport, colorMask } = this.native;
      const width = this.framebufferWidth, height = this.framebufferHeight;
      const before = {
        program: gl.getParameter(gl.CURRENT_PROGRAM), vertices: gl.getParameter(gl.VERTEX_ARRAY_BINDING),
        draw: gl.getParameter(gl.DRAW_FRAMEBUFFER_BINDING), read: gl.getParameter(gl.READ_FRAMEBUFFER_BINDING),
        unit: gl.getParameter(gl.ACTIVE_TEXTURE),
      };
      for (const flag of this.flags.keys()) disable(flag);
      colorMask(true, true, true, true);
      gl.bindFramebuffer(gl.READ_FRAMEBUFFER, this.framebuffer);
      gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, this.resolved);
      gl.blitFramebuffer(0, 0, width, height, 0, 0, width, height, gl.COLOR_BUFFER_BIT, gl.NEAREST);
      gl.invalidateFramebuffer(gl.READ_FRAMEBUFFER, [gl.COLOR_ATTACHMENT0, gl.DEPTH_STENCIL_ATTACHMENT]);
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.useProgram(this.program);
      gl.bindVertexArray(this.vertices);
      gl.activeTexture(gl.TEXTURE0);
      const texture = gl.getParameter(gl.TEXTURE_BINDING_2D);
      // Um amostrador deixado na unidade 0 valeria mais que os ajustes da textura.
      const sampler = gl.getParameter(gl.SAMPLER_BINDING);
      gl.bindSampler(0, null);
      gl.bindTexture(gl.TEXTURE_2D, this.texture);
      gl.uniform1i(this.places.eyes, 0);
      state.lens.forEach((lens, side) => {
        viewport(side * this.eyeWidth, 0, this.eyeWidth, height);
        gl.uniform2f(this.places.center, lens.center[0], 1 - lens.center[1]);
        gl.uniform4f(this.places.lens, lens.k1, lens.k2, lens.scale, this.eyeWidth / height);
        gl.uniform2f(this.places.side, side, 1 / this.eyeWidth);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      });
      gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.bindSampler(0, sampler);
      gl.activeTexture(before.unit);
      gl.bindVertexArray(before.vertices);
      gl.useProgram(before.program);
      gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, before.draw);
      gl.bindFramebuffer(gl.READ_FRAMEBUFFER, before.read);
      for (const [flag, isOn] of this.flags) if (isOn) enable(flag);
      viewport(...this.values.viewport);
      colorMask(...this.values.colorMask);
    }
  }

  let current = null;

  class VRBoxSession extends EventTarget {
    constructor() {
      super();
      this.renderState = { baseLayer: null, depthNear: 0.1, depthFar: 1000, inlineVerticalFieldOfView: null };
      this.environmentBlendMode = 'opaque';
      this.interactionMode = 'world-space';
      this.visibilityState = 'visible';
      this.enabledFeatures = ['viewer', 'local', 'local-floor'];
      this.callbacks = new Map();
      this.nextCallback = 1;
      this.timer = requestAnimationFrame(time => this.tick(time));
    }
    get inputSources() { return sources.filter((_, index) => state.hands[index]?.position); }
    updateRenderState(next) { Object.assign(this.renderState, next); }
    async requestReferenceSpace(type) { return Object.assign(new EventTarget(), { type }); }
    requestAnimationFrame(callback) { this.callbacks.set(this.nextCallback, callback); return this.nextCallback++; }
    cancelAnimationFrame(id) { this.callbacks.delete(id); }
    tick(time) {
      if (current !== this) return;
      this.timer = requestAnimationFrame(next => this.tick(next));
      const layer = this.renderState.baseLayer;
      if (!layer || !this.callbacks.size) return;
      readHands();
      const calls = [...this.callbacks.values()];
      this.callbacks.clear();
      const frame = new VRBoxFrame(this, layer);
      for (const call of calls) {
        // Um erro do jogo em um quadro não pode apagar a imagem dos seguintes.
        try { call(time, frame); } catch (error) { setTimeout(() => { throw error; }); }
      }
      layer.present();
      if (!this.hasStarted) { this.hasStarted = true; post({ type: 'started' }); }
    }
    async end() {
      if (current !== this) return;
      current = null;
      cancelAnimationFrame(this.timer);
      this.renderState.baseLayer?.release();
      this.dispatchEvent(Object.assign(new Event('end'), { session: this }));
      post({ type: 'ended' });
    }
  }

  class VRBoxFrame {
    constructor(session, layer) {
      this.session = session;
      this.layer = layer;
      this.head = state.head;
      this.hands = state.hands;
    }
    getViewerPose() {
      const { depthNear, depthFar } = this.session.renderState;
      const matrixOfView = projection(state.fov, this.layer.eyeWidth / this.layer.framebufferHeight, depthNear, depthFar);
      const head = transform(this.head), m = head.matrix, p = this.head.position;
      const views = ['left', 'right'].map((eye, index) => {
        const shift = (index ? 1 : -1) * state.eye;
        return {
          eye, projectionMatrix: matrixOfView, recommendedViewportScale: 1,
          transform: transform(pose([p[0] + m[0] * shift, p[1] + m[1] * shift, p[2] + m[2] * shift], this.head.orientation)),
        };
      });
      return { transform: head, views, emulatedPosition: false };
    }
    getPose(space) {
      const hand = this.hands[space?.hand];
      return hand?.position ? { transform: transform(hand), emulatedPosition: false } : null;
    }
  }

  const xr = Object.assign(new EventTarget(), {
    isSessionSupported: async mode => mode === 'immersive-vr',
    requestSession: async mode => {
      if (mode !== 'immersive-vr') throw new DOMException('Só immersive-vr', 'NotSupportedError');
      if (current) throw new DOMException('Já há uma sessão', 'InvalidStateError');
      return current = new VRBoxSession();
    },
  });
  Object.defineProperty(navigator, 'xr', { configurable: true, value: xr });
  window.XRWebGLLayer = VRBoxLayer;
  WebGL2RenderingContext.prototype.makeXRCompatible = async () => {};

  // ---- Com o iPhone já no headset não dá para tocar em ENTRAR: o app entra assim que a página fica pronta.
  if (config.autoEnter) {
    let last = '';
    setInterval(() => {
      if (current) return;
      const enter = document.getElementById('playBtn');
      const text = document.getElementById('playText')?.textContent ?? '';
      if (text !== last) post({ type: 'status', text: last = text });
      if (enter && !enter.disabled) enter.click();
    }, 500);
  }
})();
