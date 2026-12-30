import type { Model } from '../runtime'
import type { Frame } from './camera'
import { displayMesh } from './displayMesh'
import shader from './model.glsl?raw'
import { sceneBytes, uniforms } from './uniforms'

export async function startGL(
  canvas: HTMLCanvasElement,
  model: Model,
  load: () => Promise<Float32Array<ArrayBuffer>>,
  signal: AbortSignal,
  fallback: () => void,
) {
  signal.throwIfAborted()
  const gl = canvas.getContext('webgl2', {
    antialias: true,
    powerPreference: 'high-performance',
    failIfMajorPerformanceCaveat: true,
  })
  if (!gl || gl.isContextLost()) throw Error('WebGL2 unavailable')
  canvas.addEventListener('webglcontextlost', fallback, { once: true, signal })
  const vertices = await load()
  signal.throwIfAborted()
  const geometry = displayMesh(model, vertices)
  let resident = geometry()
  const program = gl.createProgram()
  const vao = gl.createVertexArray()
  const groundVao = gl.createVertexArray()
  const points = gl.createBuffer()
  const instances = gl.createBuffer()
  const annotations = gl.createBuffer()
  const guideVao = gl.createVertexArray()
  const scene = gl.createBuffer()
  // The same canvas may host the next model. Release only this model's resources.
  signal.addEventListener(
    'abort',
    () => {
      gl.useProgram(null)
      gl.deleteProgram(program)
      gl.deleteVertexArray(vao)
      gl.deleteVertexArray(groundVao)
      gl.deleteBuffer(points)
      gl.deleteBuffer(instances)
      gl.deleteBuffer(annotations)
      gl.deleteVertexArray(guideVao)
      gl.deleteBuffer(scene)
    },
    { once: true },
  )
  if (
    !program ||
    !vao ||
    !groundVao ||
    !points ||
    !instances ||
    !scene ||
    !annotations ||
    !guideVao
  )
    throw Error('WebGL2 allocation failed')
  for (const stage of [gl.VERTEX_SHADER, gl.FRAGMENT_SHADER]) {
    const source = gl.createShader(stage)
    if (!source) throw Error('WebGL2 shader unavailable')
    const define = stage === gl.VERTEX_SHADER ? '#define VERTEX\n' : ''
    gl.shaderSource(source, `#version 300 es\n${define}${shader}`)
    gl.compileShader(source)
    gl.attachShader(program, source)
    gl.deleteShader(source)
  }
  gl.linkProgram(program)
  if (!gl.getProgramParameter(program, gl.LINK_STATUS))
    throw Error(gl.getProgramInfoLog(program) || 'WebGL2 link failed')
  gl.useProgram(program)
  const pass = gl.getUniformLocation(program, 'drawPass')
  gl.bindVertexArray(vao)
  gl.bindBuffer(gl.ARRAY_BUFFER, points)
  gl.bufferData(gl.ARRAY_BUFFER, vertices, gl.STATIC_DRAW)
  gl.bindBuffer(gl.ARRAY_BUFFER, instances)
  gl.bufferData(
    gl.ARRAY_BUFFER,
    resident.edges.length ? resident.edges : new Float32Array(12),
    gl.STATIC_DRAW,
  )
  for (const lines of [vao, guideVao]) {
    gl.bindVertexArray(lines)
    // WebGL requires an enabled non-instanced attribute on both VAOs.
    gl.bindBuffer(gl.ARRAY_BUFFER, points)
    gl.enableVertexAttribArray(0)
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 12, 0)
    gl.bindBuffer(gl.ARRAY_BUFFER, lines === vao ? instances : annotations)
    for (let i = 0; i < 4; i++) {
      gl.enableVertexAttribArray(i + 1)
      gl.vertexAttribPointer(i + 1, 3, gl.FLOAT, false, 48, i * 12)
      gl.vertexAttribDivisor(i + 1, 1)
    }
  }
  gl.bindVertexArray(vao)
  gl.bindBufferBase(gl.UNIFORM_BUFFER, 0, scene)
  gl.bufferData(gl.UNIFORM_BUFFER, sceneBytes, gl.DYNAMIC_DRAW)
  gl.enable(gl.DEPTH_TEST)
  gl.enable(gl.BLEND)
  gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA)
  gl.polygonOffset(1, 1)
  if (gl.getError() !== gl.NO_ERROR) throw Error('WebGL2 upload failed')

  const draw = (frame: Frame, guides?: Float32Array<ArrayBuffer>) => {
    signal.throwIfAborted()
    if (gl.isContextLost()) throw Error('WebGL2 context lost')
    const { width, height } = frame
    if (canvas.width !== width) canvas.width = width
    if (canvas.height !== height) canvas.height = height
    gl.viewport(0, 0, width, height)
    const mesh = geometry(frame)
    if (mesh !== resident) {
      gl.bindBuffer(gl.ARRAY_BUFFER, points)
      gl.bufferData(gl.ARRAY_BUFFER, mesh.vertices, gl.DYNAMIC_DRAW)
      gl.bindBuffer(gl.ARRAY_BUFFER, instances)
      gl.bufferData(
        gl.ARRAY_BUFFER,
        mesh.edges.length ? mesh.edges : new Float32Array(12),
        gl.DYNAMIC_DRAW,
      )
      resident = mesh
    }
    const edgeCount = mesh.edges.length / 12
    const { data, wire, xRay, behind, front, drawGround, drawGrid } = uniforms(
      canvas,
      mesh.model,
      frame,
    )
    data[15] = mesh.capStart
    gl.bufferSubData(gl.UNIFORM_BUFFER, 0, data)
    gl.depthMask(true)
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT)
    if (drawGround || drawGrid) {
      gl.bindVertexArray(groundVao)
      gl.depthMask(false)
      gl.depthFunc(gl.ALWAYS)
      if (drawGround && !frame.emptySection) {
        gl.uniform1i(pass, -3)
        gl.drawArrays(gl.TRIANGLES, 0, 6)
      }
      if (drawGrid) {
        gl.uniform1i(pass, -2)
        gl.drawArrays(gl.LINES, 0, 116)
      }
      gl.bindVertexArray(vao)
      gl.depthMask(true)
    }
    if (!mesh.vertices.length) return
    if (!wire) {
      gl.enable(gl.POLYGON_OFFSET_FILL)
      gl.depthFunc(gl.LESS)
      gl.uniform1i(pass, xRay ? -1 : 0)
      gl.drawArrays(gl.TRIANGLES, 0, mesh.vertices.length / 3)
      gl.disable(gl.POLYGON_OFFSET_FILL)
    }
    gl.depthMask(false)
    if (!wire && xRay) {
      gl.depthFunc(gl.ALWAYS)
      gl.uniform1i(pass, 0)
      gl.drawArrays(gl.TRIANGLES, 0, mesh.vertices.length / 3)
    }
    if (behind) {
      gl.depthFunc(gl.GREATER)
      gl.uniform1i(pass, 1)
      gl.drawArraysInstanced(gl.LINES, 0, 2, edgeCount)
    }
    if (front) {
      gl.depthFunc(gl.LEQUAL)
      gl.uniform1i(pass, 2)
      gl.drawArraysInstanced(gl.LINES, 0, 2, edgeCount)
    }
    if (guides?.length) {
      gl.bindVertexArray(guideVao)
      gl.bindBuffer(gl.ARRAY_BUFFER, annotations)
      gl.bufferData(gl.ARRAY_BUFFER, guides, gl.STREAM_DRAW)
      gl.depthFunc(gl.LEQUAL)
      gl.uniform1i(pass, 2)
      gl.drawArraysInstanced(gl.LINES, 0, 2, guides.length / 12)
      gl.bindVertexArray(vao)
    }
  }
  const debug = gl.getExtension('WEBGL_debug_renderer_info')
  const adapter: string = gl.getParameter(debug?.UNMASKED_RENDERER_WEBGL ?? gl.RENDERER)
  return { draw, adapter }
}
