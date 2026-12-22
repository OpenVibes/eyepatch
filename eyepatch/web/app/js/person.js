// Finds the person in the picture, in this browser, so the backdrop can be changed. The model loads the first time it's needed.
let task, loading, last = null, busy = 0

async function load() {
  const { FilesetResolver, ImageSegmenter } = await import('../vendor/mediapipe/vision_bundle.mjs')
  const base = new URL('../vendor/mediapipe', import.meta.url).href
  const files = await FilesetResolver.forVisionTasks(base)
  const make = delegate => ImageSegmenter.createFromOptions(files, { baseOptions: { modelAssetPath: `${base}/selfie_landscape.tflite`, delegate }, runningMode: 'VIDEO', outputConfidenceMasks: true, outputCategoryMask: false })
  task = await make('GPU').catch(() => make('CPU'))
}
export const ready = () => loading ||= load()

export function find(bitmap, stage) {
  const now = performance.now()
  if (!task || now - busy < 30) return
  busy = now
  task.segmentForVideo(bitmap, now, r => {
    const m = r.confidenceMasks.at(-1), raw = m.getAsFloat32Array(), out = new Uint8Array(raw.length)
    if (!last || last.length !== raw.length) last = Float32Array.from(raw)
    for (let i = 0; i < raw.length; i++) { // steadier from one picture to the next, quicker where it really moved
      const d = Math.abs(raw[i] - last[i]), a = d > .4 ? .9 : .45
      last[i] += (raw[i] - last[i]) * a
      out[i] = last[i] * 255
    }
    stage.mask(out, m.width, m.height)
    m.close?.()
  })
}
