// Compiles a dart2wasm-generated main module from `source` which can then
// be instantiated via the `instantiate` method.
//
// `source` needs to be a `Response` object (or promise thereof) e.g. created
// via the `fetch()` JS API.
export async function compileStreaming(source) {
  const builtins = {builtins: ['js-string'], importedStringConstants: ''};
  return new CompiledApp(
      await _compileStreaming(source, builtins), builtins);
}

// Compiles a dart2wasm-generated wasm module from `bytes` which is then
// instantiable via the `instantiate` method.
export async function compile(bytes) {
  const builtins = {builtins: ['js-string'], importedStringConstants: ''};
  return new CompiledApp(await WebAssembly.compile(bytes, builtins), builtins);
}

let _isCompileStreamingSupported;
async function _compileStreaming(source, builtins) {
  _isCompileStreamingSupported ??= WebAssembly.compileStreaming(
    new Response(
      new Uint8Array([0,97,115,109,1,0,0,0,1,4,1,96,0,0,2,23,1,14,119,97,115,109,58,106,115,45,115,116,114,105,110,103,4,99,97,115,116,0,0]),
      {headers: {'Content-Type': 'application/wasm'}},
    ),
    builtins,
  ).then(() => false, (e) => e instanceof WebAssembly.CompileError);
  if (await _isCompileStreamingSupported) {
    return WebAssembly.compileStreaming(source, builtins);
  }
  return WebAssembly.compile(await (await source).arrayBuffer(), builtins);
}

class CompiledApp {
  constructor(module, builtins) {
    this.module = module;
    this.builtins = builtins;
  }

  // The second argument is an options object containing:
  // `loadDeferredModules` is a JS function that takes an array of module names
  //   matching wasm files produced by the dart2wasm compiler. It also takes a
  //   callback that should be invoked for each loaded module with 2 arguments:
  //   (1) the module name, (2) the loaded module in a format supported by
  //   `WebAssembly.compile` or `WebAssembly.compileStreaming`. The callback
  //   returns a Promise that resolves when the module is instantiated.
  //   loadDeferredModules should return a Promise that resolves when all the
  //   modules have been loaded and the callback promises have resolved.
  // `loadDeferredId` is a JS function that takes load ID produced by the
  //   compiler when the `use-load-ids` option is passed. Each load ID maps to
  //   one or more wasm files as specified in the emitted JSON file. It also
  //   takes a callback that should be invoked for each loaded module with 2
  //   arguments: (1) the module name, (2) the loaded module in a format
  //   supported by `WebAssembly.compile` or `WebAssembly.compileStreaming`.
  //   The callback returns a Promise that resolves when the module is
  //   instantiated.
  //   loadDeferredId should return a Promise that resolves when all the
  //   modules have been loaded and the callback promises have resolved.
  async instantiate(additionalImports, {loadDeferredModules, loadDeferredId} = {}) {
    let dartInstance;

    // Prints to the console
    function printToConsole(value) {
      if (typeof dartPrint == "function") {
        dartPrint(value);
        return;
      }
      if (typeof console == "object" && typeof console.log != "undefined") {
        console.log(value);
        return;
      }
      if (typeof print == "function") {
        print(value);
        return;
      }

      throw "Unable to print message: " + value;
    }

    // A special symbol attached to functions that wrap Dart functions.
    const jsWrappedDartFunctionSymbol = Symbol("JSWrappedDartFunction");

    function finalizeWrapper(dartFunction, wrapped) {
      wrapped.dartFunction = dartFunction;
      wrapped[jsWrappedDartFunctionSymbol] = true;
      return wrapped;
    }

    // Imports
    const dart2wasm = {
            AB: x0 => new Int16Array(x0),
      AC: (o, start, length) => new Uint8Array(o.buffer, o.byteOffset + start, length),
      AD: o => {
        if (o === null || o === undefined) return 0;
        if (typeof(o) === 'string') return 1;
        return 2;
      },
      AE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      AF: x0 => x0.touches,
      AG: (x0,x1) => x0.requestAnimationFrame(x1),
      AH: x0 => x0.unlock(),
      AI: x0 => x0.stopPropagation(),
      AJ: (x0,x1) => ({version: x0,sandbox: x1}),
      AK: x0 => x0.naturalWidth,
      AL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      AM: x0 => x0.firstChild,
      AN: (x0,x1,x2) => x0.setItem(x1,x2),
      AO: x0 => x0.fontManifest,
      B: s => printToConsole(s),
      BB: x0 => new Uint16Array(x0),
      BC: (o, start, length) => new Int8Array(o.buffer, o.byteOffset + start, length),
      BD: x0 => x0.tabIndex,
      BE: x0 => x0.matches,
      BF: x0 => x0.pressure,
      BG: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      BH: (x0,x1) => x0.lock(x1),
      BI: x0 => x0.disabled,
      BJ: (x0,x1) => x0.init(x1),
      BK: (x0,x1) => x0.createElement(x1),
      BL: (x0,x1,x2,x3) => x0.removeEventListener(x1,x2,x3),
      BM: () => globalThis.window,
      BN: x0 => new BroadcastChannel(x0),
      BO: x0 => x0.assetManifest,
      C: Function.prototype.call.bind(Number.prototype.toString),
      CB: x0 => new Int32Array(x0),
      CC: (x0,x1) => x0.querySelector(x1),
      CD: (x0,x1) => x0.contains(x1),
      CE: (x0,x1) => x0.matchMedia(x1),
      CF: x0 => x0.tiltY,
      CG: x0 => x0.now(),
      CH: x0 => x0.orientation,
      CI: (x0,x1) => { x0.min = x1 },
      CJ: x0 => x0.parentElement,
      CK: (x0,x1) => { x0.pointerEvents = x1 },
      CL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CO: x0 => x0.buildConfig,
      D: Function.prototype.call.bind(BigInt.prototype.toString),
      DB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI32ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      DC: (x0,x1) => x0.item(x1),
      DD: x0 => x0.activeElement,
      DE: x0 => x0.matches,
      DF: x0 => x0.tiltX,
      DG: x0 => x0.performance,
      DH: (x0,x1) => x0.querySelector(x1),
      DI: (x0,x1) => { x0.max = x1 },
      DJ: (x0,x1,x2) => x0.setAttribute(x1,x2),
      DK: (x0,x1) => { x0.height = x1 },
      DL: x0 => x0.data,
      DM: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      DN: x0 => x0.close(),
      DO: x0 => x0.length,
      E: (exn) => {
        let stackString = exn.toString();
        let frames = stackString.split('\n');
        let drop = 4;
        if (frames[0].startsWith('Error')) {
            drop += 1;
        }
        return frames.slice(drop).join('\n');
      },
      EB: x0 => new Uint32Array(x0),
      EC: x0 => x0.length,
      ED: x0 => x0.parentNode,
      EE: o => typeof o === 'function' && o[jsWrappedDartFunctionSymbol] === true,
      EF: x0 => x0.pointerType,
      EG: (d, digits) => d.toFixed(digits),
      EH: (x0,x1) => { x0.title = x1 },
      EI: (x0,x1) => { x0.disabled = x1 },
      EJ: (x0,x1) => x0.createElement(x1),
      EK: (x0,x1) => { x0.width = x1 },
      EL: (x0,x1,x2) => x0.close(x1,x2),
      EM: (x0,x1) => x0.item(x1),
      EN: (x0,x1) => x0.postMessage(x1),
      EO: x0 => x0.getReader(),
      F: () => new Error().stack,
      FB: x0 => new Float32Array(x0),
      FC: (x0,x1) => x0.querySelectorAll(x1),
      FD: x0 => x0.tagName,
      FE: f => f.dartFunction,
      FF: x0 => x0.pointerId,
      FG: x0 => x0.maxHeight,
      FH: (x0,x1) => x0.vibrate(x1),
      FI: (x0,x1) => { x0.scrollLeft = x1 },
      FJ: (x0,x1) => x0.appendChild(x1),
      FK: x0 => x0.style,
      FL: (x0,x1) => x0.close(x1),
      FM: () => new FileReader(),
      FN: (x0,x1) => { x0.onmessage = x1 },
      FO: x0 => x0.value,
      G: s => JSON.stringify(s),
      GB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmF32ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      GC: (x0,x1) => x0.getAttribute(x1),
      GD: x0 => x0.target,
      GE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      GF: x0 => x0.getCoalescedEvents(),
      GG: x0 => x0.maxWidth,
      GH: x0 => x0.arrayBuffer(),
      GI: (x0,x1) => { x0.spellcheck = x1 },
      GJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      GK: (x0,x1) => { x0.src = x1 },
      GL: x0 => x0.close(),
      GM: (x0,x1) => x0.readAsArrayBuffer(x1),
      GN: (x0,x1,x2,x3,x4,x5,x6,x7,x8,x9) => x0.drawImage(x1,x2,x3,x4,x5,x6,x7,x8,x9),
      GO: x0 => x0.done,
      H: Function.prototype.call.bind(Number.prototype.toString),
      HB: x0 => new Float64Array(x0),
      HC: x0 => x0.remove(),
      HD: x0 => x0.clientY,
      HE: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      HF: s => s.trimLeft(),
      HG: x0 => x0.minHeight,
      HH: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof ArrayBuffer) return 1;
        if (globalThis.SharedArrayBuffer !== undefined &&
            o instanceof SharedArrayBuffer) {
          return 2;
        }
        return 3;
      },
      HI: (x0,x1) => { x0.disabled = x1 },
      HJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      HK: () => globalThis.document,
      HL: (x0,x1) => x0.send(x1),
      HM: x0 => ({type: x0}),
      HN: (x0,x1) => x0.getContext(x1),
      HO: x0 => x0.read(),
      I: Function.prototype.call.bind(String.prototype.indexOf),
      IB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmF64ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      IC: (x0,x1) => x0.appendChild(x1),
      ID: x0 => x0.clientX,
      IE: (p, s, f) => p.then(s, (e) => f(e, e === undefined)),
      IF: (x0,x1) => x0[x1],
      IG: x0 => x0.minWidth,
      IH: x0 => x0.status,
      II: (a, i) => a.splice(i, 1),
      IJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      IK: x0 => x0.src,
      IL: x0 => x0.readyState,
      IM: (x0,x1) => new Blob(x0,x1),
      IN: (x0,x1) => { x0.height = x1 },
      IO: x0 => x0.body,
      J: (s, p, i) => s.lastIndexOf(p, i),
      JB: x0 => new ArrayBuffer(x0),
      JC: (x0,x1) => x0.append(x1),
      JD: (x0,x1,x2) => x0.addEventListener(x1,x2),
      JE: (o, i) => o[i],
      JF: x0 => x0.index,
      JG: (x0,x1) => x0.removeProperty(x1),
      JH: (x0,x1) => x0.fetch(x1),
      JI: (a, l) => a.length = l,
      JJ: x0 => x0.requestFullscreen(),
      JK: x0 => x0.close(),
      JL: (x0,x1) => { x0.binaryType = x1 },
      JM: x0 => x0.size,
      JN: (x0,x1) => { x0.width = x1 },
      JO: (x0,x1) => new OffscreenCanvas(x0,x1),
      K: (exn) => {
        if (exn instanceof Error) {
          return exn.stack;
        } else {
          return null;
        }
      },
      KB: (x0,x1,x2) => new Uint8Array(x0,x1,x2),
      KC: (x0,x1,x2,x3) => x0.setProperty(x1,x2,x3),
      KD: (x0,x1,x2) => x0.setAttribute(x1,x2),
      KE: o => o.length,
      KF: s => s.toUpperCase(),
      KG: (x0,x1) => x0.add(x1),
      KH: x0 => x0.content,
      KI: a => a.pop(),
      KJ: x0 => x0.webkitEnterFullscreen(),
      KK: x0 => x0.height,
      KL: (a, l) => a.length = l,
      KM: x0 => x0.name,
      KN: (x0,x1) => x0.transferFromImageBitmap(x1),
      KO: x0 => x0.assetBase,
      L: o => o === undefined,
      LB: (x0,x1,x2) => new DataView(x0,x1,x2),
      LC: x0 => x0.style,
      LD: (x0,x1) => x0.closest(x1),
      LE: o => {
        if (o === undefined) return 1;
        var type = typeof o;
        if (type === 'boolean') return 2;
        if (type === 'number') return 3;
        if (type === 'string') return 4;
        if (o instanceof Array) return 5;
        if (ArrayBuffer.isView(o)) {
          if (o instanceof Int8Array) return 6;
          if (o instanceof Uint8Array) return 7;
          if (o instanceof Uint8ClampedArray) return 8;
          if (o instanceof Int16Array) return 9;
          if (o instanceof Uint16Array) return 10;
          if (o instanceof Int32Array) return 11;
          if (o instanceof Uint32Array) return 12;
          if (o instanceof Float32Array) return 13;
          if (o instanceof Float64Array) return 14;
          if (o instanceof DataView) return 15;
        }
        if (o instanceof ArrayBuffer) return 16;
        // Feature check for `SharedArrayBuffer` before doing a type-check.
        if (globalThis.SharedArrayBuffer !== undefined &&
            o instanceof SharedArrayBuffer) {
            return 17;
        }
        if (o instanceof Promise) return 18;
        return 19;
      },
      LF: x0 => x0.flags,
      LG: x0 => x0.data,
      LH: x0 => x0.document,
      LI: x0 => new WeakRef(x0),
      LJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LK: x0 => x0.width,
      LL: (x0,x1) => { x0.visibility = x1 },
      LM: x0 => x0.type,
      LN: x0 => x0.rasterEndMilliseconds,
      LO: x0 => x0.loader,
      M: o => String(o),
      MB: (o, p) => o[p],
      MC: x0 => x0.debugShowSemanticsNodes,
      MD: (ms, c) =>
      setTimeout(() => dartInstance.exports.$invokeCallback(c),ms),
      ME: x0 => x0.language,
      MF: (a, s) => a.join(s),
      MG: (x0,x1) => x0.removeAttribute(x1),
      MH: () => typeof dartUseDateNowForTicks !== "undefined",
      MI: x0 => x0.deref(),
      MJ: (x0,x1,x2) => x0.addEventListener(x1,x2),
      MK: (x0,x1,x2,x3,x4,x5) => x0.createImageBitmap(x1,x2,x3,x4,x5),
      ML: (x0,x1,x2) => ({amount: x0,memo: x1,metadata: x2}),
      MM: x0 => x0.result,
      MN: x0 => x0.rasterStartMilliseconds,
      MO: () => globalThis._flutter,
      N: (c) =>
      queueMicrotask(() => dartInstance.exports.$invokeCallback(c)),
      NB: (o) => new DataView(o.buffer, o.byteOffset, o.byteLength),
      NC: o => o,
      ND: (handle) => clearTimeout(handle),
      NE: (x0,x1,x2,x3) => x0.register(x1,x2,x3),
      NF: (x0,x1) => x0.error(x1),
      NG: (x0,x1) => { x0.value = x1 },
      NH: () => Date.now(),
      NI: () => globalThis.WeakRef,
      NJ: x0 => x0.fullscreenElement,
      NK: (x0,x1) => x0.createImageBitmap(x1),
      NL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      NM: x0 => x0.length,
      NN: x0 => x0.imageBitmaps,
      O: (x0,x1) => x0.didCreateEngineInitializer(x1),
      OB: Function.prototype.call.bind(Object.getOwnPropertyDescriptor(DataView.prototype, 'byteLength').get),
      OC: o => {
        if (o === undefined || o === null) return 0;
        if (typeof o === 'boolean') return 1;
        return 2;
      },
      OD: x0 => x0.maxTouchPoints,
      OE: () => globalThis.window.FinalizationRegistry,
      OF: () => globalThis.console,
      OG: (x0,x1) => { x0.value = x1 },
      OH: () => 1000 * performance.now(),
      OI: (o, offsetInBytes, lengthInBytes) => {
        var dst = new ArrayBuffer(lengthInBytes);
        new Uint8Array(dst).set(new Uint8Array(o, offsetInBytes, lengthInBytes));
        return new DataView(dst);
      },
      OJ: (x0,x1) => { x0.controls = x1 },
      OK: x0 => new Blob(x0),
      OL: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      OM: x0 => x0.files,
      ON: x0 => x0.canvasKitMaximumSurfaces,
      P: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      PB: o => o.byteOffset,
      PC: (x0,x1) => x0.warn(x1),
      PD: x0 => x0.platform,
      PE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      PF: s => s.trimRight(),
      PG: x0 => x0.value,
      PH: x0 => x0.debugSkipFontRetryDelay,
      PI: (a, s, e) => a.slice(s, e),
      PJ: x0 => x0.play(),
      PK: x0 => x0.close(),
      PL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      PM: (x0,x1) => { x0.accept = x1 },
      PN: x0 => x0.nextSibling,
      Q: (wasmFunction,f) => finalizeWrapper(f, function() { return wasmFunction(f,arguments.length) }),
      QB: o => o.buffer,
      QC: x0 => x0.console,
      QD: s => new Date(s * 1000).getTimezoneOffset() * 60,
      QE: x0 => new window.FinalizationRegistry(x0),
      QF: x0 => x0.blur(),
      QG: x0 => x0.selectionDirection,
      QH: x0 => new Uint8Array(x0),
      QI: x0 => x0.pop(),
      QJ: (x0,x1) => { x0.innerHTML = x1 },
      QK: x0 => x0.naturalHeight,
      QL: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      QM: (x0,x1) => { x0.multiple = x1 },
      QN: (x0,x1) => x0.debug(x1),
      R: (x0,x1) => ({initializeEngine: x0,autoStart: x1}),
      RB: Function.prototype.call.bind(DataView.prototype.getUint8),
      RC: () => globalThis.window,
      RD: Date.now,
      RE: (x0,x1) => x0.unregister(x1),
      RF: x0 => x0.button,
      RG: x0 => x0.selectionStart,
      RH: (x0,x1,x2) => x0.set(x1,x2),
      RI: () => {
        return typeof process != "undefined" &&
               Object.prototype.toString.call(process) == "[object process]" &&
               process.platform == "win32"
      },
      RJ: x0 => x0.paused,
      RK: x0 => x0.naturalWidth,
      RL: (x0,x1,x2,x3) => ({onReadyForServerApproval: x0,onReadyForServerCompletion: x1,onCancel: x2,onError: x3}),
      RM: (x0,x1) => { x0.draggable = x1 },
      RN: x0 => x0.hostElement,
      S: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      SB: (b, o) => new DataView(b, o),
      SC: (o, c) => o instanceof c,
      SD: (x0,x1) => x0.contains(x1),
      SE: x0 => x0.preventDefault(),
      SF: (x0,x1) => x0.prepend(x1),
      SG: x0 => x0.selectionEnd,
      SH: x0 => x0.buffer,
      SI: () => {
        // On browsers return `globalThis.location.href`
        if (globalThis.location != null) {
          return globalThis.location.href;
        }
        return null;
      },
      SJ: x0 => x0.muted,
      SK: (x0,x1) => { x0.src = x1 },
      SL: (x0,x1,x2) => x0.createPayment(x1,x2),
      SM: (x0,x1) => { x0.type = x1 },
      SN: x0 => x0.location,
      T: x0 => new Promise(x0),
      TB: (b, o, l) => new DataView(b, o, l),
      TC: (x0,x1) => x0.exec(x1),
      TD: (decoder, codeUnits) => decoder.decode(codeUnits),
      TE: x0 => x0.parent,
      TF: x0 => x0.parentElement,
      TG: x0 => x0.value,
      TH: x0 => x0.wasmMemory,
      TI: () => new AbortController(),
      TJ: (x0,x1) => { x0.bottom = x1 },
      TK: x0 => x0.displayHeight,
      TL: x0 => x0.stop(),
      TM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      TN: (x0,x1) => x0.getModifierState(x1),
      U: (x0,x1,x2) => x0.call(x1,x2),
      UB: Function.prototype.call.bind(DataView.prototype.getFloat64),
      UC: x0 => x0.length,
      UD: () => new TextDecoder("utf-8", {fatal: true}),
      UE: x0 => x0.timeStamp,
      UF: x0 => x0.innerHeight,
      UG: x0 => x0.selectionDirection,
      UH: () => globalThis.window._flutter_skwasmInstance,
      UI: (x0,x1,x2,x3,x4,x5) => ({method: x0,headers: x1,body: x2,credentials: x3,redirect: x4,signal: x5}),
      UJ: (x0,x1) => { x0.right = x1 },
      UK: x0 => x0.displayWidth,
      UL: x0 => x0.getTracks(),
      UM: x0 => x0.arrayBuffer(),
      UN: x0 => x0.metaKey,
      V: (constructor, args) => {
        const factoryFunction = constructor.bind.apply(
            constructor, [null, ...args]);
        return new factoryFunction();
      },
      VB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Float64Array) return 1;
        return 2;
      },
      VC: (x0,x1) => { x0.lastIndex = x1 },
      VD: () => new TextDecoder("utf-8", {fatal: false}),
      VE: (x0,x1) => x0.hasAttribute(x1),
      VF: x0 => x0.innerWidth,
      VG: x0 => x0.selectionStart,
      VH: x0 => x0.fontFallbackBaseUrl,
      VI: (x0,x1) => globalThis.fetch(x0,x1),
      VJ: (x0,x1) => { x0.left = x1 },
      VK: x0 => x0.duration,
      VL: x0 => x0.stop(),
      VM: x0 => x0.mimeType,
      VN: x0 => x0.altKey,
      W: x0 => new Array(x0),
      WB: Function.prototype.call.bind(DataView.prototype.setFloat64),
      WC: (s, m) => {
        try {
          return new RegExp(s, m);
        } catch (e) {
          return String(e);
        }
      },
      WD: (a, i, v) => a[i] = v,
      WE: x0 => x0.type,
      WF: x0 => x0.height,
      WG: x0 => x0.selectionEnd,
      WH: (x0,x1,x2) => x0.slice(x1,x2),
      WI: (x0,x1) => x0.get(x1),
      WJ: (x0,x1) => { x0.zIndex = x1 },
      WK: (x0,x1) => ({frameIndex: x0,completeFramesOnly: x1}),
      WL: (x0,x1) => { x0.srcObject = x1 },
      WM: (x0,x1) => { x0.onstop = x1 },
      WN: x0 => x0.ctrlKey,
      X: o => [o],
      XB: (t, s) => t.set(s),
      XC: o => o instanceof RegExp,
      XD: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI8ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      XE: (x0,x1) => x0.getModifierState(x1),
      XF: x0 => x0.width,
      XG: (x0,x1) => { x0.name = x1 },
      XH: (x0,x1) => x0.decode(x1),
      XI: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1,x2) { return wasmFunction(f,arguments.length,x0,x1,x2) }),
      XJ: (x0,x1) => { x0.userSelect = x1 },
      XK: (x0,x1) => x0.decode(x1),
      XL: x0 => x0.state,
      XM: () => ({}),
      XN: x0 => x0.isComposing,
      Y: (o0, o1) => [o0, o1],
      YB: Function.prototype.call.bind(DataView.prototype.setFloat32),
      YC: (string, times) => string.repeat(times),
      YD: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI32ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      YE: x0 => x0.buttons,
      YF: x0 => x0.clientHeight,
      YG: (x0,x1) => { x0.placeholder = x1 },
      YH: (x0,x1) => x0.adoptText(x1),
      YI: (x0,x1) => x0.forEach(x1),
      YJ: (x0,x1) => { x0.border = x1 },
      YK: x0 => x0.image,
      YL: x0 => new Blob(x0),
      YM: x0 => ({mimeType: x0}),
      YN: x0 => x0.code,
      Z: (o0, o1, o2) => [o0, o1, o2],
      ZB: Function.prototype.call.bind(DataView.prototype.getFloat32),
      ZC: x0 => x0.dotAll,
      ZD: (s) => +s,
      ZE: x0 => x0.ctrlKey,
      ZF: x0 => x0.clientWidth,
      ZG: (x0,x1) => { x0.autocomplete = x1 },
      ZH: x0 => x0.first(),
      ZI: x0 => x0.name,
      ZJ: (x0,x1) => { x0.borderRadius = x1 },
      ZK: x0 => x0.close(),
      ZL: x0 => globalThis.URL.createObjectURL(x0),
      ZM: (x0,x1) => new MediaRecorder(x0,x1),
      ZN: x0 => x0.repeat,
      a: (o0, o1, o2, o3) => [o0, o1, o2, o3],
      aB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Float32Array) return 1;
        return 2;
      },
      aC: x0 => x0.unicode,
      aD: s => {
        if (!/^\s*[+-]?(?:Infinity|NaN|(?:\.\d+|\d+(?:\.\d*)?)(?:[eE][+-]?\d+)?)\s*$/.test(s)) {
          return NaN;
        }
        return parseFloat(s);
      },
      aE: x0 => x0.getBoundingClientRect(),
      aF: x0 => x0.isConnected,
      aG: (x0,x1) => { x0.type = x1 },
      aH: x0 => x0.next(),
      aI: x0 => x0.statusText,
      aJ: (x0,x1) => { x0.justifyContent = x1 },
      aK: (x0,x1,x2,x3,x4) => ({type: x0,data: x1,premultiplyAlpha: x2,colorSpaceConversion: x3,preferAnimation: x4}),
      aL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      aM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      aN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      b: (x0,x1,x2) => { x0[x1] = x2 },
      bB: Function.prototype.call.bind(DataView.prototype.getUint32),
      bC: x0 => x0.ignoreCase,
      bD: s => s.trim(),
      bE: x0 => x0.y,
      bF: x0 => x0.head,
      bG: (x0,x1) => { x0.name = x1 },
      bH: x0 => x0.current(),
      bI: x0 => x0.url,
      bJ: (x0,x1) => { x0.alignItems = x1 },
      bK: x0 => new window.ImageDecoder(x0),
      bL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      bM: (x0,x1) => x0.start(x1),
      bN: x0 => x0.userAgent,
      c: o => o,
      cB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Uint32Array) return 1;
        return 2;
      },
      cC: x0 => x0.multiline,
      cD: x0 => x0.classList,
      cE: x0 => x0.x,
      cF: (x0,x1) => { x0.content = x1 },
      cG: (x0,x1) => { x0.placeholder = x1 },
      cH: (x0,x1) => new Intl.v8BreakIterator(x0,x1),
      cI: x0 => x0.status,
      cJ: (x0,x1) => { x0.display = x1 },
      cK: x0 => x0.name,
      cL: x0 => globalThis.URL.revokeObjectURL(x0),
      cM: (x0,x1) => { x0.ondataavailable = x1 },
      cN: (x0,x1) => x0.key(x1),
      d: (o, p) => o[p],
      dB: Function.prototype.call.bind(DataView.prototype.getInt32),
      dC: (string, token) => string.split(token),
      dD: x0 => x0.relatedTarget,
      dE: x0 => x0.top,
      dF: (x0,x1) => { x0.name = x1 },
      dG: (x0,x1) => { x0.scrollTop = x1 },
      dH: x0 => x0.v8BreakIterator,
      dI: x0 => x0.getReader(),
      dJ: (x0,x1) => { x0.onclick = x1 },
      dK: x0 => x0.repetitionCount,
      dL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      dM: x0 => x0.data,
      dN: x0 => x0.length,
      e: () => globalThis,
      eB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Int32Array) return 1;
        return 2;
      },
      eC: o => o instanceof Array,
      eD: x0 => x0.hasFocus(),
      eE: x0 => x0.left,
      eF: (x0,x1) => x0.removeChild(x1),
      eG: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      eH: () => globalThis.Intl,
      eI: x0 => x0.read(),
      eJ: x0 => x0.pause(),
      eK: x0 => x0.frameCount,
      eL: (x0,x1) => { x0.currentTime = x1 },
      eM: x0 => globalThis.MediaRecorder.isTypeSupported(x0),
      eN: (x0,x1) => x0.query(x1),
      f: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      fB: o => o instanceof Uint16Array,
      fC: (a, i) => a[i],
      fD: x0 => x0.shiftKey,
      fE: x0 => x0.scrollTop,
      fF: x0 => x0.firstChild,
      fG: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      fH: (x0,x1) => x0.segment(x1),
      fI: x0 => x0.value,
      fJ: (x0,x1) => { x0.pointerEvents = x1 },
      fK: x0 => x0.selectedTrack,
      fL: (x0,x1) => { x0.onseeked = x1 },
      fM: (x0,x1) => { x0.transform = x1 },
      fN: x0 => x0.state,
      g: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      gB: Function.prototype.call.bind(DataView.prototype.getUint16),
      gC: a => a.length,
      gD: x0 => x0.body,
      gE: x0 => x0.offsetTop,
      gF: x0 => x0.viewConstraints,
      gG: s => {
        if (/[[\]{}()*+?.\\^$|]/.test(s)) {
            s = s.replace(/[[\]{}()*+?.\\^$|]/g, '\\$&');
        }
        return s;
      },
      gH: x0 => x0.index,
      gI: x0 => x0.done,
      gJ: (x0,x1) => { x0.inset = x1 },
      gK: x0 => x0.completed,
      gL: (x0,x1) => x0.getContext(x1),
      gM: x0 => x0.enumerateDevices(),
      gN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      h: (x0,x1) => ({addView: x0,removeView: x1}),
      hB: o => o instanceof Int16Array,
      hC: (x0,x1) => x0.test(x1),
      hD: x0 => x0.visibilityState,
      hE: x0 => x0.scrollLeft,
      hF: x0 => x0.hostElement,
      hG: x0 => x0.keyCode,
      hH: x0 => x0.next(),
      hI: x0 => x0.cancel(),
      hJ: (x0,x1) => { x0.alt = x1 },
      hK: x0 => x0.ready,
      hL: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      hM: x0 => x0.kind,
      hN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      i: (l, r) => l === r,
      iB: Function.prototype.call.bind(DataView.prototype.getInt16),
      iC: x0 => x0.userAgent,
      iD: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      iE: x0 => x0.offsetLeft,
      iF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      iG: (x0,x1) => x0.scrollIntoView(x1),
      iH: x0 => x0.value,
      iI: x0 => x0.body,
      iJ: (x0,x1) => { x0.src = x1 },
      iK: x0 => x0.tracks,
      iL: (x0,x1,x2) => x0.toDataURL(x1,x2),
      iM: x0 => x0.mediaDevices,
      iN: (x0,x1,x2) => ({enableHighAccuracy: x0,timeout: x1,maximumAge: x2}),
      j: x0 => x0.random(),
      jB: o => o instanceof Uint8ClampedArray,
      jC: x0 => x0.navigator,
      jD: x0 => x0.disconnect(),
      jE: x0 => x0.offsetParent,
      jF: x0 => ({runApp: x0}),
      jG: x0 => x0.multiViewEnabled,
      jH: x0 => x0.done,
      jI: x0 => x0.headers,
      jJ: (x0,x1) => { x0.cursor = x1 },
      jK: () => globalThis.window.ImageDecoder,
      jL: x0 => x0.height,
      jM: x0 => x0.navigator,
      jN: (x0,x1,x2,x3) => x0.getCurrentPosition(x1,x2,x3),
      k: o => o,
      kB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Uint8Array) return 1;
        return 2;
      },
      kC: Function.prototype.call.bind(String.prototype.toLowerCase),
      kD: x0 => new Intl.Locale(x0),
      kE: x0 => x0.offsetY,
      kF: Function.prototype.call.bind(DataView.prototype.getBigInt64),
      kG: (x0,x1) => x0.replaceWith(x1),
      kH: (o, m, a) => o[m].apply(o, a),
      kI: x0 => x0.signal,
      kJ: (x0,x1) => { x0.overflow = x1 },
      kK: x0 => x0.decode(),
      kL: x0 => x0.width,
      kM: x0 => x0.getVideoTracks(),
      kN: x0 => x0.message,
      l: o => {
        if (o === undefined || o === null) return 0;
        if (typeof o === 'number') return 1;
        return 2;
      },
      lB: Function.prototype.call.bind(DataView.prototype.setInt32),
      lC: Object.is,
      lD: x0 => x0.region,
      lE: x0 => x0.offsetX,
      lF: Function.prototype.call.bind(DataView.prototype.setBigInt64),
      lG: (x0,x1) => { x0.className = x1 },
      lH: x0 => x0.iterator,
      lI: x0 => x0.abort(),
      lJ: (x0,x1) => { x0.position = x1 },
      lK: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      lL: (x0,x1) => { x0.height = x1 },
      lM: x0 => x0.getSettings(),
      lN: x0 => x0.code,
      m: () => globalThis.Math,
      mB: Function.prototype.call.bind(DataView.prototype.setUint32),
      mC: x0 => x0.vendor,
      mD: x0 => x0.script,
      mE: (o, p, r) => o.replace(p, () => r),
      mF: (o, start, length) => new BigInt64Array(o.buffer, o.byteOffset + start, length),
      mG: (x0,x1) => { x0.tabIndex = x1 },
      mH: () => globalThis.Symbol,
      mI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      mJ: () => globalThis.document,
      mK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      mL: x0 => x0.videoHeight,
      mM: x0 => x0.facingMode,
      mN: x0 => x0.speed,
      n: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      nB: Function.prototype.call.bind(DataView.prototype.setInt16),
      nC: (x0,x1) => x0.createTextNode(x1),
      nD: x0 => x0.language,
      nE: (o, p, r) => o.replaceAll(p, () => r),
      nF: (x0,x1,x2,x3) => x0.pushState(x1,x2,x3),
      nG: (x0,x1) => { x0.action = x1 },
      nH: (x0,x1) => new Intl.Segmenter(x0,x1),
      nI: (x0,x1,x2) => x0.authenticate(x1,x2),
      nJ: (x0,x1) => { x0.backgroundColor = x1 },
      nK: (x0,x1,x2) => x0.addEventListener(x1,x2),
      nL: (x0,x1) => { x0.width = x1 },
      nM: x0 => ({facingMode: x0}),
      nN: x0 => x0.heading,
      o: b => !!b,
      oB: Function.prototype.call.bind(DataView.prototype.setUint16),
      oC: (x0,x1) => { x0.id = x1 },
      oD: x0 => x0.languages,
      oE: x0 => x0.deltaMode,
      oF: x0 => x0.history,
      oG: (x0,x1) => { x0.method = x1 },
      oH: x0 => x0.Segmenter,
      oI: x0 => x0.accessToken,
      oJ: (x0,x1) => { x0.objectFit = x1 },
      oK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      oL: x0 => x0.videoWidth,
      oM: (x0,x1) => ({video: x0,audio: x1}),
      oN: x0 => x0.accuracy,
      p: () => globalThis.document,
      pB: Function.prototype.call.bind(DataView.prototype.setUint8),
      pC: (x0,x1) => { x0.nonce = x1 },
      pD: (x0,x1) => x0.observe(x1),
      pE: x0 => x0.deltaY,
      pF: x0 => x0.search,
      pG: (x0,x1) => { x0.noValidate = x1 },
      pH: () => new TextDecoder(),
      pI: (o, t) => typeof o === t,
      pJ: (x0,x1) => { x0.height = x1 },
      pK: x0 => x0.send(),
      pL: x0 => x0.readyState,
      pM: (x0,x1) => x0.getUserMedia(x1),
      pN: x0 => x0.altitudeAccuracy,
      q: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qB: Function.prototype.call.bind(DataView.prototype.setInt8),
      qC: x0 => x0.nonce,
      qD: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      qE: x0 => x0.deltaX,
      qF: x0 => x0.location,
      qG: x0 => x0.click(),
      qH: (map, o, v) => map.set(o, v),
      qI: x0 => x0.user,
      qJ: (x0,x1) => { x0.width = x1 },
      qK: x0 => x0.status,
      qL: x0 => x0.duration,
      qM: (x0,x1) => x0.getRandomValues(x1),
      qN: x0 => x0.altitude,
      r: (x0,x1) => x0.focus(x1),
      rB: Function.prototype.call.bind(DataView.prototype.getInt8),
      rC: () => globalThis.window.flutterConfiguration,
      rD: x0 => new ResizeObserver(x0),
      rE: x0 => x0.wheelDeltaY,
      rF: x0 => x0.pathname,
      rG: (x0,x1) => x0.getElementsByClassName(x1),
      rH: (map, o) => map.get(o),
      rI: x0 => x0.network,
      rJ: x0 => x0.style,
      rK: x0 => x0.response,
      rL: (x0,x1) => { x0.onerror = x1 },
      rM: () => globalThis.crypto,
      rN: x0 => x0.timestamp,
      s: () => ({}),
      sB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Int8Array) return 1;
        return 2;
      },
      sC: (x0,x1) => x0.attachShadow(x1),
      sD: (x0,x1) => x0.getPropertyValue(x1),
      sE: x0 => x0.wheelDeltaX,
      sF: (x0,x1,x2,x3) => x0.replaceState(x1,x2,x3),
      sG: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmF32ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      sH: () => new WeakMap(),
      sI: x0 => x0.status,
      sJ: (x0,x1) => { x0.poster = x1 },
      sK: (x0,x1,x2) => x0.setRequestHeader(x1,x2),
      sL: (x0,x1) => { x0.onloadeddata = x1 },
      sM: l => new DataView(new ArrayBuffer(l)),
      sN: x0 => x0.longitude,
      t: (o, p, v) => o[p] = v,
      tB: (o, start, length) => new Float64Array(o.buffer, o.byteOffset + start, length),
      tC: (x0,x1) => x0.createElement(x1),
      tD: x0 => globalThis.parseFloat(x0),
      tE: x0 => x0.bottom,
      tF: o => {
        const proto = Object.getPrototypeOf(o);
        return proto === Object.prototype || proto === null;
      },
      tG: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmF64ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      tH: (handle) => clearInterval(handle),
      tI: x0 => x0.transaction,
      tJ: (x0,x1) => { x0.preload = x1 },
      tK: (x0,x1) => { x0.responseType = x1 },
      tL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      tM: (x0,x1) => x0.getItem(x1),
      tN: x0 => x0.latitude,
      u: () => [],
      uB: (o, start, length) => new Float32Array(o.buffer, o.byteOffset + start, length),
      uC: x0 => x0.scale,
      uD: (x0,x1) => x0.getComputedStyle(x1),
      uE: x0 => x0.right,
      uF: o => Object.keys(o),
      uG: (x0,x1) => x0.dispatchEvent(x1),
      uH: (ms, c) =>
      setInterval(() => dartInstance.exports.$invokeCallback(c), ms),
      uI: x0 => x0.metadata,
      uJ: (x0,x1) => { x0.playsInline = x1 },
      uK: () => new XMLHttpRequest(),
      uL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      uM: x0 => x0.localStorage,
      uN: x0 => x0.coords,
      v: (a, i) => a.push(i),
      vB: (o, start, length) => new Uint32Array(o.buffer, o.byteOffset + start, length),
      vC: x0 => x0.visualViewport,
      vD: x0 => x0.documentElement,
      vE: x0 => x0.clientY,
      vF: x0 => x0.state,
      vG: (x0,x1) => x0.createEvent(x1),
      vH: () => Date.now(),
      vI: x0 => x0.memo,
      vJ: (x0,x1) => { x0.autoplay = x1 },
      vK: () => new Array(),
      vL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      vM: (x0,x1,x2,x3) => x0.replaceState(x1,x2,x3),
      vN: x0 => x0.permissions,
      w: x0 => new Int8Array(x0),
      wB: (o, start, length) => new Int32Array(o.buffer, o.byteOffset + start, length),
      wC: x0 => x0.devicePixelRatio,
      wD: x0 => x0.computedStyleMap(),
      wE: x0 => x0.clientX,
      wF: x0 => x0.hash,
      wG: (x0,x1,x2,x3) => x0.initEvent(x1,x2,x3),
      wH: (x0,x1,x2) => x0.insertBefore(x1,x2),
      wI: x0 => x0.amount,
      wJ: (x0,x1) => { x0.loop = x1 },
      wK: (x0,x1) => new WebSocket(x0,x1),
      wL: (x0,x1) => x0.removeChild(x1),
      wM: x0 => x0.history,
      wN: x0 => x0.geolocation,
      x: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI8ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      xB: (o, start, length) => new Uint16Array(o.buffer, o.byteOffset + start, length),
      xC: x0 => x0.height,
      xD: (x0,x1) => x0.get(x1),
      xE: x0 => x0.changedTouches,
      xF: x0 => x0.state,
      xG: x0 => x0.readText(),
      xH: x0 => x0.id,
      xI: x0 => x0.user_uid,
      xJ: (x0,x1) => { x0.muted = x1 },
      xK: x0 => x0.reason,
      xL: x0 => x0.click(),
      xM: x0 => x0.href,
      xN: (x0,x1) => x0.querySelector(x1),
      y: x0 => new Uint8Array(x0),
      yB: (o, start, length) => new Int16Array(o.buffer, o.byteOffset + start, length),
      yC: x0 => x0.width,
      yD: (o, p) => p in o,
      yE: x0 => x0.key,
      yF: (x0,x1) => x0.go(x1),
      yG: x0 => x0.clipboard,
      yH: x0 => x0.offsetHeight,
      yI: x0 => x0.identifier,
      yJ: (x0,x1) => { x0.src = x1 },
      yK: x0 => x0.code,
      yL: (o, a) => o + a,
      yM: x0 => x0.location,
      yN: (x0,x1) => { x0.id = x1 },
      z: x0 => new Uint8ClampedArray(x0),
      zB: (o, start, length) => new Uint8ClampedArray(o.buffer, o.byteOffset + start, length),
      zC: x0 => x0.screen,
      zD: (x0,x1) => { x0.textContent = x1 },
      zE: x0 => x0.identifier,
      zF: (x0,x1) => x0.querySelectorAll(x1),
      zG: (x0,x1) => x0.writeText(x1),
      zH: x0 => x0.offsetWidth,
      zI: (o) => {
        const typeofValue = typeof o;
        return (typeofValue === 'object') ||
            typeofValue === 'function';
      },
      zJ: x0 => x0.naturalHeight,
      zK: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      zL: x0 => x0.children,
      zM: (x0,x1) => x0.removeItem(x1),
      zN: x0 => x0.extraAssets,

    };

    const baseImports = {
      _: dart2wasm,
      Math: Math,
      Date: Date,
      Object: Object,
      Array: Array,
      Reflect: Reflect,
      WebAssembly: {
        JSTag: WebAssembly.JSTag,
      },
      "": new Proxy({}, { get(_, prop) { return prop; } }),

    };

    

    dartInstance = await WebAssembly.instantiate(this.module, {
      ...baseImports,
      ...additionalImports,
      
    });

    return new InstantiatedApp(this, dartInstance);
  }
}

class InstantiatedApp {
  constructor(compiledApp, instantiatedModule) {
    this.compiledApp = compiledApp;
    this.instantiatedModule = instantiatedModule;
  }

  // Call the main function with the given arguments.
  invokeMain(...args) {
    this.instantiatedModule.exports.$invokeMain(args);
  }
}
