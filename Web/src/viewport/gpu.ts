import type { Model } from '../runtime'
import type { Frame } from './camera'
import { sceneBytes, uniforms } from './uniforms'
import shader from './model.wgsl?raw'
import { displayMesh } from './displayMesh'

export async function startGPU(
  canvas: HTMLCanvasElement,
  model: Model,
  load: () => Promise<Float32Array<ArrayBuffer>>,
  signal: AbortSignal,
  fallback: () => void,
) {
  const adapter = await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' })
  if (!adapter || adapter.info?.isFallbackAdapter) throw Error('WebGPU unavailable')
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
  const fail = () => {
    if (!signal.aborted) fallback()
  }
  void device.lost.then(fail)
  device.addEventListener('uncapturederror', fail, { signal })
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
  const [pipeline, depthOnly, translucent, outline, occluded, shadowPipeline, gridPipeline] =
    await Promise.all([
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
      device.createRenderPipelineAsync({
        ...base,
        primitive: { topology: 'triangle-list' },
        vertex: { module, entryPoint: 'shadowVert', buffers: [] },
        fragment: { module, entryPoint: 'shadowFrag', targets: [blended] },
        depthStencil: { format: 'depth24plus', depthWriteEnabled: false, depthCompare: 'always' },
      }),
      device.createRenderPipelineAsync({
        ...base,
        primitive: { topology: 'line-list' },
        vertex: { module, entryPoint: 'gridVert', buffers: [] },
        fragment: { module, entryPoint: 'gridFrag', targets: [blended] },
        depthStencil: { format: 'depth24plus', depthWriteEnabled: false, depthCompare: 'always' },
      }),
    ])
  signal.throwIfAborted()
  const vertices = await load()
  signal.throwIfAborted()
  const geometry = displayMesh(model, vertices)
  let resident = geometry()
  function upload(values: Float32Array<ArrayBuffer>, previous?: GPUBuffer) {
    if (previous && previous.size < values.byteLength) {
      previous.destroy()
      previous = undefined
    }
    const target =
      previous ??
      device.createBuffer({
        size: Math.max(4, values.byteLength),
        usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST,
      })
    if (values.length) device.queue.writeBuffer(target, 0, values)
    return target
  }
  let buffer = upload(vertices),
    instances = upload(resident.edges)
  const scene = device.createBuffer({
    size: sceneBytes,
    usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
  })
  const bind = device.createBindGroup({
    layout: pipeline.getBindGroupLayout(0),
    entries: [{ binding: 0, resource: { buffer: scene } }],
  })
  let color: GPUTexture, depth: GPUTexture
  let colorView: GPUTextureView, depthView: GPUTextureView

  let annotations: GPUBuffer | undefined
  const draw = (frame: Frame, guides?: Float32Array<ArrayBuffer>) => {
    const { width, height } = frame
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
      colorView = color.createView()
      depthView = depth.createView()
    }
    const mesh = geometry(frame)
    if (mesh !== resident) {
      buffer = upload(mesh.vertices, buffer)
      instances = upload(mesh.edges, instances)
      resident = mesh
    }
    const { data, wire, front, behind, xRay, drawGround, drawGrid } = uniforms(
      canvas,
      mesh.model,
      frame,
    )
    data[15] = mesh.capStart
    device.queue.writeBuffer(scene, 0, data)
    const encoder = device.createCommandEncoder()
    const pass = encoder.beginRenderPass({
      colorAttachments: [
        {
          view: colorView,
          resolveTarget: context.getCurrentTexture().createView(),
          clearValue: [0, 0, 0, 0],
          loadOp: 'clear',
          storeOp: 'discard',
        },
      ],
      depthStencilAttachment: {
        view: depthView,
        depthClearValue: 1,
        depthLoadOp: 'clear',
        depthStoreOp: 'discard',
      },
    })
    pass.setBindGroup(0, bind)
    if (drawGround && !frame.emptySection) {
      pass.setPipeline(shadowPipeline)
      pass.draw(6)
    }
    if (drawGrid) {
      pass.setPipeline(gridPipeline)
      pass.draw(116)
    }
    if (!wire) {
      pass.setVertexBuffer(0, buffer)
      pass.setPipeline(xRay ? depthOnly : pipeline)
      pass.draw(mesh.vertices.length / 3)
      if (xRay) {
        pass.setPipeline(translucent)
        pass.draw(mesh.vertices.length / 3)
      }
    }
    pass.setVertexBuffer(0, instances)
    if (behind) {
      pass.setPipeline(occluded)
      pass.draw(2, mesh.edges.length / 12)
    }
    if (front) {
      pass.setPipeline(outline)
      pass.draw(2, mesh.edges.length / 12)
    }
    if (guides?.length) {
      annotations = upload(guides, annotations)
      pass.setVertexBuffer(0, annotations)
      pass.setPipeline(outline)
      pass.draw(2, guides.length / 12)
    }
    pass.end()
    device.queue.submit([encoder.finish()])
  }
  const info = adapter.info
  return {
    draw,
    adapter: info?.description || [info?.vendor, info?.architecture].filter(Boolean).join(' '),
  }
}
