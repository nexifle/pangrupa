import { memo, useEffect, useState } from 'react'
import Markdown, { type Components } from 'react-markdown'
import { Collapsible } from '@base-ui/react/collapsible'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { Attachment01Icon, Copy01Icon, SparkleIcon } from '@hugeicons/core-free-icons'
import { download, type Attachment, type Message } from './runtime'
import { Pgs } from './Pgs'

export function lineCount(script: string) {
  const count = script.trimEnd().split('\n').length
  return `${count} ${count === 1 ? 'line' : 'lines'}`
}

export function CodeBlock({ code, language }: { code: string; language: string }) {
  const [open, setOpen] = useState(false)
  const [feedback, setFeedback] = useState('')
  useEffect(() => {
    if (!feedback) return
    const timer = setTimeout(() => setFeedback(''), 1200)
    return () => clearTimeout(timer)
  }, [feedback])
  return (
    <Collapsible.Root
      open={open}
      onOpenChange={setOpen}
      className="code-block rounded-lg border border-border bg-card"
    >
      <div className="flex items-center gap-1 px-2 py-1">
        <strong className="truncate">{language || 'PGS'}</strong>
        <span className="grow shrink-0 text-xs text-muted-foreground">{lineCount(code)}</span>
        <button
          type="button"
          className="inline-flex items-center gap-1 rounded-md px-1 py-1 text-xs hover:bg-selection"
          onClick={async () => {
            try {
              await navigator.clipboard.writeText(code)
              setFeedback('Copied')
            } catch {
              setFeedback('Copy failed')
            }
          }}
        >
          <Icon icon={Copy01Icon} size={14} />
          <span aria-live="polite">{feedback || 'Copy'}</span>
        </button>
        <Collapsible.Trigger className="grid rounded-md px-1 py-1 text-xs hover:bg-selection">
          <span className="invisible col-start-1 row-start-1" aria-hidden="true">
            Collapse
          </span>
          <span className="col-start-1 row-start-1">{open ? 'Collapse' : 'Show'}</span>
        </Collapsible.Trigger>
      </div>
      <Collapsible.Panel className="code-panel rounded-b-lg">
        <pre
          tabIndex={0}
          className="max-h-56 overflow-auto rounded-b-lg bg-editor p-2 font-mono text-xs text-editor-foreground"
        >
          {!language || language === 'PGS' || language === 'PANGRUPA' ? (
            <Pgs source={code} />
          ) : (
            code
          )}
        </pre>
      </Collapsible.Panel>
    </Collapsible.Root>
  )
}

// Treat replies as text, even when Markdown requests remote images or links.
// No raw HTML, network fetches, or clickable provider-generated destinations.
const components: Components = {
  pre({ node }) {
    const code = node?.children[0]
    if (code?.type !== 'element' || code.children[0]?.type !== 'text') return null
    const language = String(code.properties.className ?? '')
      .replace(/^language-/, '')
      .toUpperCase()
    return <CodeBlock code={code.children[0].value.replace(/\n$/, '')} language={language} />
  },
  img({ alt }) {
    return alt
  },
  a({ children }) {
    return children
  },
  ul({ children }) {
    return <ul className="list-disc space-y-1.5 pl-4 marker:text-clay">{children}</ul>
  },
  ol({ children, start }) {
    return (
      <ol start={start} className="list-decimal space-y-1.5 pl-5">
        {children}
      </ol>
    )
  },
  code({ children }) {
    return <code className="rounded bg-inset px-1 font-mono text-xs">{children}</code>
  },
}

export function FilePreview({ file }: { file: File }) {
  const [src, setSrc] = useState('')
  useEffect(() => {
    if (!file.type.startsWith('image/') || file.name.toLowerCase().endsWith('.stl')) return
    const url = URL.createObjectURL(file)
    setSrc(url)
    return () => URL.revokeObjectURL(url)
  }, [file])
  return (
    <>
      {src ? (
        <img src={src} alt="" className="size-8 rounded-md object-cover" />
      ) : (
        <Icon icon={Attachment01Icon} size={16} />
      )}
      <span className="min-w-0 grow truncate text-left">{file.name}</span>
    </>
  )
}

export function Files({ items }: { items: Attachment[] }) {
  return items.map(({ name, data, mime }, index) => (
    <button
      key={index}
      type="button"
      className="flex w-full items-center gap-1 rounded-md p-1 text-xs text-muted-foreground"
      disabled={!data}
      title={data ? 'Download ' + name : 'Original file not stored'}
      onClick={() => {
        const bytes = Uint8Array.from(atob(data), (c) => c.charCodeAt(0))
        download(
          new Blob([bytes], { type: 'application/octet-stream' }),
          mime === 'text/plain' ? 'reference.txt' : name,
        )
      }}
    >
      {data && mime.startsWith('image/') ? (
        <img
          loading="lazy"
          alt=""
          className="size-10 rounded-md object-cover"
          src={`data:${mime};base64,${data}`}
        />
      ) : (
        <Icon icon={Attachment01Icon} size={14} />
      )}
      <span className="truncate">{name}</span>
    </button>
  ))
}

export const Bubble = memo(function Bubble({
  role,
  text,
  attachments,
  buildMs,
  repaired,
  error,
  errorDetail,
  files,
}: Message & { files?: File[] }) {
  const user = role === 'user'
  return (
    <article
      className={user ? 'ml-auto w-fit max-w-11/12 rounded-xl bg-selection px-3 py-2' : 'space-y-2'}
    >
      <h3 className={`flex items-center gap-1.5 text-xs font-semibold ${user ? 'sr-only' : ''}`}>
        {!user && <Icon icon={SparkleIcon} size={14} className="text-clay" />}
        {user ? 'You' : 'Pangrupa'}
        {!!buildMs && (
          <span className="ml-auto font-normal text-muted-foreground">{buildMs} ms build</span>
        )}
      </h3>
      {user ? (
        <p className="whitespace-pre-wrap wrap-anywhere">{text}</p>
      ) : (
        text !== error && (
          <div className="space-y-2 wrap-anywhere">
            <Markdown skipHtml components={components}>
              {text}
            </Markdown>
          </div>
        )
      )}
      {attachments && <Files items={attachments} />}
      {files?.map((file, i) => (
        <div key={i} className="flex items-center gap-1 py-1 text-xs">
          <FilePreview file={file} />
        </div>
      ))}
      {repaired && (
        <p className="text-xs text-muted-foreground">Fixed automatically after a failed attempt.</p>
      )}
      {error && (
        <p role="alert" className="text-danger wrap-anywhere">
          {error}
        </p>
      )}
      {errorDetail && (
        <details>
          <summary className="rounded-md px-1 text-xs font-semibold">Error details</summary>
          <p className="mt-1 whitespace-pre-wrap wrap-anywhere">{errorDetail}</p>
        </details>
      )}
    </article>
  )
})
