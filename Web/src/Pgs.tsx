import { memo, useLayoutEffect, useRef, type ComponentProps, type ReactNode } from 'react'

// Mirror PangrupaScript/Lexer.swift, but tolerate partial tokens while typing or streaming.
// Consume both range operators before looking for a leading-dot fraction.
const token =
  /\/\/[^\r\n]*|\/\*[\s\S]*?(?:\*\/|$)|"(?:[^"\\\r\n]|\\[^\r\n])*"?|\.\.[.<]|(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?|[a-zA-Z_]\w*/g
const keywords = new Set(['let', 'var', 'if', 'else', 'for', 'in', 'func', 'return'])

function kind(text: string, source: string, end: number) {
  if (text[0] === '/') return 'comment'
  if (text[0] === '"') return 'string'
  if (text.startsWith('..')) return
  if (text === 'true' || text === 'false' || /^[.\d]/.test(text)) return 'literal'
  if (keywords.has(text)) return 'keyword'
  while (source[end] === ' ' || source[end] === '\t') end++
  if (source[end] === ':') return 'label'
  if (text === 'Plane' || (source[end] === '(' && /^[A-Z]/.test(text))) return 'type'
  if (source[end] === '(') return 'call'
}

export const Pgs = memo(function Pgs({ source }: { source: string }) {
  // Bound work and DOM size for untrusted replies. Never truncate the underlying script.
  if (source.length > 65536) return source
  const nodes: ReactNode[] = []
  let start = 0
  for (const { 0: text, index } of source.matchAll(token)) {
    const end = index + text.length
    const style = kind(text, source, end)
    if (!style) continue
    if (nodes.length >= 4096) return source
    if (index > start) nodes.push(source.slice(start, index))
    nodes.push(
      <span key={index} className={`pgs-${style}`}>
        {text}
      </span>,
    )
    start = end
  }
  nodes.push(source.slice(start))
  return nodes
})

// Keep native editing, selection, undo and accessibility. Only the ink is mirrored.
export function ScriptInput({ value, ...props }: ComponentProps<'textarea'> & { value: string }) {
  const input = useRef<HTMLTextAreaElement>(null)
  const mirror = useRef<HTMLPreElement>(null)
  function sync() {
    mirror.current!.scrollTop = input.current!.scrollTop
    mirror.current!.scrollLeft = input.current!.scrollLeft
  }
  useLayoutEffect(sync, [value])
  const layer =
    'absolute inset-0 size-full overflow-y-scroll rounded-lg p-3 font-mono text-ui leading-relaxed whitespace-pre-wrap wrap-break-word'
  return (
    <div className="pgs-input relative min-h-0 flex-1 rounded-lg bg-background">
      <pre aria-hidden="true" ref={mirror} className={`${layer} pointer-events-none select-none`}>
        <Pgs source={value} />
        {value.endsWith('\n') && '\u200b'}
      </pre>
      <textarea
        {...props}
        ref={input}
        value={value}
        onScroll={sync}
        className={`${layer} resize-none bg-transparent inset-ring-1 inset-ring-border`}
      />
    </div>
  )
}
