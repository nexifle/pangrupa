import type { CADService, Model } from '../runtime'
import { projection, type Frame } from './camera'
import { decodeMesh } from './mesh'
import shader from './model.wgsl?raw'
import { featureEdges } from './edges'

export async function startGPU(
  canvas: HTMLCanvasElement,
  model: Model,
  cad: CADService,
  signal: AbortSignal,
  fallback: () => void,
) {
  const adapter = await navigator.gpu?.requestAdapter()
  if (!adapter) throw Error('WebGPU unavailable')
  signal.throwIfAborted()
  const device = await adapter.requestDevice()
  if (signal.aborted) {
    device.destroy()
    signal.throwIfAborted()
  }
  const context = canvas.getContext('webgpu')
  signal.addEventListener(
    'abort',
    () => {
      context?.unconfigure()
      device.destroy()
    },
    { once: true },
  )
  if (!context) throw Error('WebGPU canvas unavailable')
  void device.lost.then(fallback)
  device.addEventListener('uncapturederror', fallback)
  const format = navigator.gpu.getPreferredCanvasFormat()
  context.configure({ device, format, alphaMode: 'premultiplied' })
  const module = device.createShaderModule({ code: shader })
  const base: GPURenderPipelineDescriptor = {
    layout: 'auto',
    multisample: { count: 4 },
    vertex: {
      module,
      entryPoint: 'project',
      buffers: [
        { arrayStride: 12, attributes: [{ shaderLocation: 0, offset: 0, format: 'float32x3' }] },
      ],
    },
    fragment: { module, entryPoint: 'shade', targets: [{ format }] },
    // Match the desktop GL polygon offset: let coplanar feature lines win.
    depthStencil: {
      format: 'depth24plus',
      depthWriteEnabled: true,
      depthCompare: 'less',
      depthBias: 1,
      depthBiasSlopeScale: 1,
    },
  }
  const [pipeline, outline] = await Promise.all([
    device.createRenderPipelineAsync(base),
    device.createRenderPipelineAsync({
      ...base,
      primitive: { topology: 'line-list' },
      fragment: { module, entryPoint: 'outline', targets: [{ format }] },
      depthStencil: { format: 'depth24plus', depthWriteEnabled: false, depthCompare: 'less-equal' },
    }),
  ])
  signal.throwIfAborted()
  const vertices = decodeMesh(await cad.mesh(model.modelId, signal), model)
  signal.throwIfAborted()
  const buffer = device.createBuffer({
    size: vertices.byteLength,
    usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST,
  })
  device.queue.writeBuffer(buffer, 0, vertices)
  const indices = featureEdges(vertices)
  const index = device.createBuffer({
    size: Math.max(indices.byteLength, 4),
    usage: GPUBufferUsage.INDEX | GPUBufferUsage.COPY_DST,
  })
  if (indices.length) device.queue.writeBuffer(index, 0, indices)
  const scene = device.createBuffer({
    size: 8 * 16,
    usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
  })
  const bind = device.createBindGroup({
    layout: pipeline.getBindGroupLayout(0),
    entries: [{ binding: 0, resource: { buffer: scene } }],
  })
  const edgeBind = device.createBindGroup({
    layout: outline.getBindGroupLayout(0),
    entries: [{ binding: 0, resource: { buffer: scene } }],
  })
  let color: GPUTexture, depth: GPUTexture

  return (frame: Frame) => {
    const { width, height, panX, panY, selectedPartId } = frame
    if (!color || canvas.width !== width || canvas.height !== height) {
      canvas.width = width
      canvas.height = height
      const texture = (format: GPUTextureFormat) =>
        device.createTexture({
          size: [width, height],
          format,
          sampleCount: 4,
          usage: GPUTextureUsage.RENDER_ATTACHMENT,
        })
      color?.destroy()
      depth?.destroy()
      color = texture(format)
      depth = texture('depth24plus')
    }
    const { right, up, eye, center, radius, scale } = projection(model, frame)
    const part = model.parts.find((p) => p.id === selectedPartId)
    const start = 3 * (part?.firstTriangle ?? 0)
    // Theme tokens are sRGB hex, shared with the local raster palette.
    const style = getComputedStyle(canvas)
    const rgb = (name: string) => {
      const hex = style.getPropertyValue(name).trim()
      return [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    }
    device.queue.writeBuffer(
      scene,
      0,
      new Float32Array([
        ...right,
        (2 * scale) / width,
        ...up,
        (2 * scale) / height,
        ...eye,
        0.49 / radius,
        ...center,
        0,
        2 * panX,
        -2 * panY,
        start,
        start + 3 * (part?.triangleCount ?? 0),
        ...rgb('--viewport-material'),
        1,
        ...rgb('--viewport-selection'),
        1,
        ...rgb('--viewport-edge'),
        1,
      ]),
    )
    const encoder = device.createCommandEncoder()
    const pass = encoder.beginRenderPass({
      colorAttachments: [
        {
          view: color.createView(),
          resolveTarget: context.getCurrentTexture().createView(),
          clearValue: [0, 0, 0, 0],
          loadOp: 'clear',
          storeOp: 'discard',
        },
      ],
      depthStencilAttachment: {
        view: depth.createView(),
        depthClearValue: 1,
        depthLoadOp: 'clear',
        depthStoreOp: 'discard',
      },
    })
    pass.setPipeline(pipeline)
    pass.setBindGroup(0, bind)
    pass.setVertexBuffer(0, buffer)
    pass.draw(model.triangleCount * 3)
    if (frame.showEdges && indices.length) {
      pass.setPipeline(outline)
      pass.setBindGroup(0, edgeBind)
      pass.setIndexBuffer(index, 'uint32')
      pass.drawIndexed(indices.length)
    }
    pass.end()
    device.queue.submit([encoder.finish()])
  }
}
