const CDN = 'https://cdn.jsdelivr.net/npm/onnxruntime-web@1.31.1/dist/';
const T = 192, M = 16, NUCLEO = T - 2 * M;   // mosaico, margen y parte útil
const MAX_PIXELES = 16_000_000;              // Safari no admite lienzos mucho mayores

const $ = id => document.getElementById(id);
let original = null, urlOriginal = '', urlMejorada = '', blobMejorado = null;
let ort, sesion, cancelado = false, ocupado = false;

const leer = k => { try { return localStorage.getItem(k) || ''; } catch { return ''; } };
const escribir = (k, v) => { try { localStorage.setItem(k, v); } catch {} };
$('clave').value = leer('clave');
$('clave').onchange = e => escribir('clave', e.target.value.trim());

function lienzo(w, h) {
  const c = document.createElement('canvas');
  c.width = w; c.height = h;
  return c;
}
const contexto = c => c.getContext('2d', { willReadFrequently: true });
const aBlob = c => new Promise((ok, mal) =>
  c.toBlob(b => b ? ok(b) : mal(new Error('No hay memoria para crear la foto.')), 'image/jpeg', 0.94));
const pausa = () => new Promise(r => setTimeout(r));

let flujo = null, lado = 'environment', turno = 0;

function apagarCamara() {
  turno++;
  flujo?.getTracks().forEach(t => t.stop());
  flujo = null;
  $('video').srcObject = null;
  $('camaraViva').hidden = true;
  $('otras').hidden = false;
}

// Cámara en vivo dentro de la página.
async function encenderCamara() {
  if (ocupado) return;
  apagarCamara();
  const mio = turno;
  $('camaraViva').hidden = false;
  $('otras').hidden = true;
  $('visor').hidden = $('ayuda').hidden = $('controles').hidden = $('resultado').hidden = true;
  $('mensaje').textContent = '';
  try {
    const nuevo = await navigator.mediaDevices.getUserMedia({
      audio: false,
      video: { facingMode: lado, width: { ideal: 4032 }, height: { ideal: 3024 } }
    });
    if (mio !== turno) { nuevo.getTracks().forEach(t => t.stop()); return; }
    flujo = nuevo;
    $('video').srcObject = flujo;
    $('video').classList.toggle('espejo', lado === 'user');
  } catch {
    if (mio !== turno) return;
    apagarCamara();
    $('mensaje').textContent = 'No se pudo abrir la cámara. Revisa el permiso o usa "Foto en máxima calidad".';
  }
}

async function usarFoto(fuente, ancho, alto) {
  const r = Math.min(1, Math.sqrt(MAX_PIXELES / (ancho * alto)));
  original = lienzo(Math.floor(ancho * r), Math.floor(alto * r));
  contexto(original).drawImage(fuente, 0, 0, original.width, original.height);
  URL.revokeObjectURL(urlOriginal); URL.revokeObjectURL(urlMejorada);
  urlOriginal = URL.createObjectURL(await aBlob(original));
  urlMejorada = ''; blobMejorado = null;
  apagarCamara();
  $('vista').src = urlOriginal;
  $('visor').hidden = $('ayuda').hidden = $('controles').hidden = false;
  $('resultado').hidden = true;
  $('mensaje').textContent = `${original.width}×${original.height} px`;
}

async function disparar() {
  const v = $('video');
  if (flujo && v.videoWidth) await usarFoto(v, v.videoWidth, v.videoHeight);
}

async function cargar(evento) {
  const archivo = evento.target.files[0];
  evento.target.value = '';
  if (!archivo || ocupado) return;
  const url = URL.createObjectURL(archivo);
  try {
    const img = new Image();
    img.src = url;
    await img.decode();                       // el navegador ya aplica la orientación
    await usarFoto(img, img.naturalWidth, img.naturalHeight);
  } catch {
    $('mensaje').textContent = 'No se pudo abrir esa foto.';
  } finally {
    URL.revokeObjectURL(url);
  }
}

async function prepararModelo() {
  if (sesion) return;
  ort = await import(CDN + 'ort.webgpu.min.mjs');
  ort.env.wasm.wasmPaths = CDN;
  ort.env.wasm.numThreads = 1;
  const modelo = await (await fetch('modelo.onnx')).arrayBuffer();
  const prueba = async proveedor => {
    const s = await ort.InferenceSession.create(modelo.slice(0), { executionProviders: [proveedor] });
    await s.run({ input: new ort.Tensor('float32', new Float32Array(3 * T * T), [1, 3, T, T]) });
    return s;
  };
  try {
    if (!navigator.gpu) throw new Error('sin WebGPU');
    sesion = await prueba('webgpu');
  } catch {
    sesion = await prueba('wasm');
  }
}

async function ampliar(origen, escala) {
  const W = origen.width, H = origen.height, src = contexto(origen);
  const salida = lienzo(W * escala, H * escala), dst = contexto(salida);
  dst.imageSmoothingQuality = 'high';
  const cols = Math.ceil(W / NUCLEO), filas = Math.ceil(H / NUCLEO), total = cols * filas;
  const entrada = new Float32Array(3 * T * T), trozo = lienzo(1, 1);
  const inicio = performance.now();

  for (let f = 0; f < filas; f++) for (let c = 0; c < cols; c++) {
    if (cancelado) throw new Error('Cancelado.');
    const x = c * NUCLEO, y = f * NUCLEO;
    const w = Math.min(NUCLEO, W - x), h = Math.min(NUCLEO, H - y);
    const x0 = Math.max(0, x - M), y0 = Math.max(0, y - M);
    const d = src.getImageData(x0, y0, Math.min(W, x - M + T) - x0, Math.min(H, y - M + T) - y0);
    for (let j = 0; j < T; j++) {
      const sy = Math.min(d.height - 1, Math.max(0, y - M + j - y0));   // repite bordes
      for (let i = 0; i < T; i++) {
        const sx = Math.min(d.width - 1, Math.max(0, x - M + i - x0));
        const p = (sy * d.width + sx) * 4, q = j * T + i;
        for (let k = 0; k < 3; k++) entrada[k * T * T + q] = d.data[p + k] / 255;
      }
    }
    const res = await sesion.run({ input: new ort.Tensor('float32', entrada, [1, 3, T, T]) });
    const out = res.output.data, G = T * 4;
    const img = new ImageData(w * 4, h * 4);
    for (let j = 0; j < h * 4; j++) for (let i = 0; i < w * 4; i++) {
      const q = (j + M * 4) * G + i + M * 4, p = (j * w * 4 + i) * 4;
      img.data[p] = out[q] * 255;
      img.data[p + 1] = out[G * G + q] * 255;
      img.data[p + 2] = out[2 * G * G + q] * 255;
      img.data[p + 3] = 255;
    }
    trozo.width = w * 4; trozo.height = h * 4;
    trozo.getContext('2d').putImageData(img, 0, 0);
    dst.drawImage(trozo, x * escala, y * escala, w * escala, h * escala);

    const hechos = f * cols + c + 1;
    $('barra').value = hechos / total;
    const falta = Math.ceil((performance.now() - inicio) / hechos * (total - hechos) / 1000);
    $('mensaje').textContent = `Mejorando… faltan unos ${falta} s`;
    await pausa();
  }
  return salida;
}

async function pedirAjustes(origen, clave) {
  const r = Math.min(1, 1024 / Math.max(origen.width, origen.height));
  const mini = lienzo(Math.round(origen.width * r), Math.round(origen.height * r));
  contexto(mini).drawImage(origen, 0, 0, mini.width, mini.height);
  const claves = ['exposure', 'contrast', 'saturation', 'shadows', 'highlights', 'warmth', 'sharpness'];
  const properties = Object.fromEntries(claves.map(k => [k, { type: 'number' }]));
  properties.explanation = { type: 'string' };

  const resp = await fetch('https://api.anthropic.com/v1/messages', {
    method: 'POST',
    headers: {
      'x-api-key': clave,
      'anthropic-version': '2023-06-01',
      'content-type': 'application/json',
      'anthropic-dangerous-direct-browser-access': 'true'
    },
    body: JSON.stringify({
      model: 'claude-sonnet-5-6',
      max_tokens: 4000,
      output_config: { format: { type: 'json_schema', schema: {
        type: 'object', properties, required: [...claves, 'explanation'], additionalProperties: false } } },
      messages: [{ role: 'user', content: [
        { type: 'image', source: { type: 'base64', media_type: 'image/jpeg',
          data: mini.toDataURL('image/jpeg', 0.85).split(',')[1] } },
        { type: 'text', text: `Eres un editor fotográfico. Recomienda ajustes sutiles y naturales.
Rangos (entre paréntesis, el valor neutro): exposure -1 a 1 (0); contrast 0.85 a 1.2 (1);
saturation 0.8 a 1.25 (1); shadows 0 a 0.7 (0, aclara sombras); highlights 0.5 a 1 (1, menor recupera luces);
warmth -1 a 1 (0, positivo es más cálido); sharpness 0 a 0.6 (0).
explanation: una frase corta en español sobre lo que corriges.` }
      ] }]
    })
  });
  if (!resp.ok) throw new Error(`Claude respondió con error ${resp.status}.`);
  const texto = (await resp.json()).content.find(b => b.type === 'text')?.text;
  if (!texto) throw new Error('Claude no devolvió ajustes.');
  return JSON.parse(texto);
}

// Ajustes pixel a pixel, por franjas para gastar poca memoria.
async function ajustar(c, a) {
  const lim = (v, min, max) => Math.min(max, Math.max(min, Number(v) || 0));
  const exp = 2 ** lim(a.exposure, -1, 1), con = lim(a.contrast, 0.85, 1.2);
  const sat = lim(a.saturation, 0.8, 1.25), som = lim(a.shadows, 0, 0.7);
  const luc = lim(a.highlights, 0.5, 1), cal = lim(a.warmth, -1, 1);
  const nit = lim(a.sharpness, 0, 0.6);
  const ctx = contexto(c), W = c.width, H = c.height, FRANJA = 256;
  let anterior = null;                       // última fila original de la franja previa
  for (let y0 = 0; y0 < H; y0 += FRANJA) {
    const h = Math.min(FRANJA, H - y0), extra = y0 + h < H ? 1 : 0;
    const img = ctx.getImageData(0, y0, W, h + extra), d = img.data, s = d.slice();
    const luma = p => 0.2126 * s[p] + 0.7152 * s[p + 1] + 0.0722 * s[p + 2];
    for (let y = 0; y < h; y++) for (let x = 0; x < W; x++) {
      const p = (y * W + x) * 4, l = luma(p);
      let detalle = 0;
      if (nit) {
        const arriba = y > 0 ? luma(p - W * 4)
          : anterior ? 0.2126 * anterior[x * 4] + 0.7152 * anterior[x * 4 + 1] + 0.0722 * anterior[x * 4 + 2] : l;
        const abajo = y + 1 < h + extra ? luma(p + W * 4) : l;
        const izq = x > 0 ? luma(p - 4) : l, der = x < W - 1 ? luma(p + 4) : l;
        detalle = nit * (l - (arriba + abajo + izq + der) / 4);
      }
      const n = Math.min(1, l / 255 * exp);
      // ganancia de tono: aclara sombras y baja luces altas
      const tono = exp * (1 + som * (1 - n) ** 3) * (1 - (1 - luc) * n * n);
      const gris = l * tono;
      const calidez = [1 + 0.12 * cal, 1, 1 - 0.12 * cal];
      for (let k = 0; k < 3; k++) {
        let v = gris + (s[p + k] * tono - gris) * sat;
        v = (v - 128) * con + 128;
        d[p + k] = v * calidez[k] + detalle;
      }
    }
    anterior = s.slice((h - 1) * W * 4, h * W * 4);
    ctx.putImageData(img, 0, y0, 0, 0, W, h);
    await pausa();
  }
}

async function mejorar() {
  const usar = $('usarClaude').checked, clave = $('clave').value.trim();
  if (usar && !clave) {
    document.querySelector('details').open = true;
    $('mensaje').textContent = 'Pega tu clave de API o desmarca Claude.';
    return;
  }
  ocupado = true; cancelado = false;
  $('otras').hidden = $('maxima').hidden = true;
  $('mejorar').disabled = true;
  $('barra').hidden = $('cancelar').hidden = false;
  $('barra').value = 0;
  $('resultado').hidden = true;
  const notas = [];
  try {
    let ajustes = null;
    if (usar) {
      $('mensaje').textContent = 'Claude está analizando la foto…';
      try { ajustes = await pedirAjustes(original, clave); }
      catch (e) { notas.push(`Sin ajustes de color. ${e.message}`); }
    }
    let escala = Number($('escala').value);
    while (escala > 1 && original.width * original.height * escala * escala > MAX_PIXELES) escala /= 2;
    if (escala !== Number($('escala').value)) notas.push(`Se usó ${escala}× por el tamaño de la foto.`);

    $('mensaje').textContent = 'Preparando el modelo…';
    await prepararModelo();
    const final = await ampliar(original, escala);
    if (ajustes) {
      $('mensaje').textContent = 'Ajustando color…';
      await ajustar(final, ajustes);
      notas.unshift(ajustes.explanation);
    }
    blobMejorado = await aBlob(final);
    URL.revokeObjectURL(urlMejorada);
    urlMejorada = URL.createObjectURL(blobMejorado);
    $('vista').src = urlMejorada;
    $('resultado').hidden = false;
    $('comparar').textContent = 'Ver original';
    notas.push(`${original.width}×${original.height} → ${final.width}×${final.height} px`);
    final.width = final.height = 1;            // libera memoria en iOS
  } catch (e) {
    notas.push(e.message || 'No se pudo mejorar la foto.');
  }
  ocupado = false;
  $('otras').hidden = $('maxima').hidden = false;
  $('mejorar').disabled = false;
  $('barra').hidden = $('cancelar').hidden = true;
  $('mensaje').textContent = notas.join('\n');
}

async function guardar() {
  const archivo = new File([blobMejorado], 'foto-nitida.jpg', { type: 'image/jpeg' });
  if (navigator.canShare?.({ files: [archivo] })) {
    try { await navigator.share({ files: [archivo] }); } catch {}
  } else {
    const a = document.createElement('a');
    a.href = urlMejorada; a.download = archivo.name; a.click();
  }
}

$('camara').onchange = cargar;
document.querySelectorAll('.galeria').forEach(e => { e.onchange = cargar; });
$('abrirCamara').onclick = encenderCamara;
$('disparar').onclick = disparar;
$('girar').onclick = () => { lado = lado === 'user' ? 'environment' : 'user'; encenderCamara(); };
// iOS corta la cámara al salir de la app: se vuelve a abrir al regresar.
document.addEventListener('visibilitychange', () => {
  if ($('camaraViva').hidden) return;
  if (document.hidden) { turno++; flujo?.getTracks().forEach(t => t.stop()); flujo = null; }
  else encenderCamara();
});
$('mejorar').onclick = mejorar;
$('cancelar').onclick = () => { cancelado = true; };
$('guardar').onclick = guardar;
$('visor').onclick = () => $('visor').classList.toggle('zoom');
$('comparar').onclick = () => {
  const viendoMejorada = $('vista').src === urlMejorada;
  $('vista').src = viendoMejorada ? urlOriginal : urlMejorada;
  $('comparar').textContent = viendoMejorada ? 'Ver mejorada' : 'Ver original';
};

encenderCamara();   // la app abre directamente en la cámara
