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
    layout: device.createPipelineLayout({
      bindGroupLayouts: [
        device.createBindGroupLayout({
          entries: [
            { binding: 0, visibility: GPUShaderStage.VERTEX | GPUShaderStage.FRAGMENT, buffer: {} },
          ],
        }),
      ],
    }),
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
  const blend: GPUBlendComponent = { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' }
  const blended = { format, blend: { color: blend, alpha: blend } }
  const lines = (behind: boolean) =>
    device.createRenderPipelineAsync({
      ...base,
      primitive: { topology: 'line-list' },
      vertex: {
        module,
        entryPoint: 'line',
        buffers: [
          {
            arrayStride: 48,
            stepMode: 'instance',
            attributes: [0, 1, 2, 3].map((shaderLocation) => ({
              shaderLocation,
              offset: shaderLocation * 12,
              format: 'float32x3' as const,
            })),
          },
        ],
      },
      fragment: { module, entryPoint: behind ? 'occluded' : 'outline', targets: [blended] },
      depthStencil: {
        format: 'depth24plus',
        depthWriteEnabled: false,
        depthCompare: behind ? 'greater' : 'less-equal',
      },
    })
  const [pipeline, depthOnly, translucent, outline, occluded] = await Promise.all([
    device.createRenderPipelineAsync(base),
    device.createRenderPipelineAsync({
      ...base,
      fragment: { module, entryPoint: 'depthOnly', targets: [{ format, writeMask: 0 }] },
    }),
    device.createRenderPipelineAsync({
      ...base,
      fragment: { module, entryPoint: 'shade', targets: [blended] },
      depthStencil: { format: 'depth24plus', depthWriteEnabled: false, depthCompare: 'always' },
    }),
    lines(false),
    lines(true),
  ])
  signal.throwIfAborted()
  const vertices = decodeMesh(await cad.mesh(model.modelId, signal), model)
  signal.throwIfAborted()
  const buffer = device.createBuffer({
    size: vertices.byteLength,
    usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST,
  })
  device.queue.writeBuffer(buffer, 0, vertices)
  const edges = featureEdges(vertices)
  const instances = device.createBuffer({
    size: Math.max(edges.byteLength, 4),
    usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST,
  })
  if (edges.length) device.queue.writeBuffer(instances, 0, edges)
  const scene = device.createBuffer({
    size: 11 * 16,
    usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
  })
  const bind = device.createBindGroup({
    layout: pipeline.getBindGroupLayout(0),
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
    const { right, up, eye, center, radius, scale, invDistance, shift, near } = projection(
      model,
      frame,
    )
    const { faceStyle, xRay, showBackEdges } = frame
    const wire = faceStyle === 'wireframe',
      hidden = faceStyle === 'hiddenLine',
      mono = faceStyle === 'monochrome'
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
        ...rgb(hidden ? '--viewport-hidden' : mono ? '--viewport-mono' : '--viewport-material'),
        1,
        ...rgb(hidden ? '--viewport-hidden' : mono ? '--viewport-mono' : '--viewport-selection'),
        1,
        ...rgb('--viewport-edge'),
        1,
        invDistance,
        shift,
        near,
        Number(!!showBackEdges),
        hidden ? 1 : mono ? 2 : 0,
        Number(!!xRay),
        width,
        height,
        ...rgb('--viewport-reverse'),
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
    pass.setBindGroup(0, bind)
    if (!wire) {
      pass.setVertexBuffer(0, buffer)
      pass.setPipeline(xRay ? depthOnly : pipeline)
      pass.draw(model.triangleCount * 3)
      if (xRay) {
        pass.setPipeline(translucent)
        pass.draw(model.triangleCount * 3)
      }
    }
    const front = wire || hidden || frame.showEdges
    pass.setVertexBuffer(0, instances)
    if (!wire && (showBackEdges || (xRay && front))) {
      pass.setPipeline(occluded)
      pass.draw(2, edges.length / 12)
    }
    if (front) {
      pass.setPipeline(outline)
      pass.draw(2, edges.length / 12)
    }
    pass.end()
    device.queue.submit([encoder.finish()])
  }
}
