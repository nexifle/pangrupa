import { useMutation } from '@tanstack/react-query'
import {
  CodeIcon,
  CubeIcon,
  Download04Icon,
  Layers01Icon,
  Triangle01Icon,
  ViewIcon,
} from '@hugeicons/core-free-icons'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { download, type Draft, type Model, type Runtime } from './runtime'
import { portable } from './runtime/portable'

const formats = [
  ['stl', 'STL mesh', Triangle01Icon],
  ['3mf', '3MF model', Layers01Icon],
  ['step', 'STEP model', CubeIcon],
  ['glb', 'GLB scene', ViewIcon],
] as const

// Preserve the suffix even when the browser replaces forbidden path characters
// or the file system limits an individual name to 255 UTF-8 bytes.
export function fileStem(name: string) {
  const clean = name
    .replace(/[\\/:*?"<>|\p{Cc}\p{Bidi_Control}]/gu, '_')
    .trim()
    .replace(/^\.+|[. ]+$/g, '')
  const encoder = new TextEncoder()
  let bytes = 0
  let stem = ''
  for (const c of clean) {
    bytes += encoder.encode(c).length
    if (bytes > 230) break
    stem += c
  }
  return stem || 'part'
}

interface ExportFile {
  label: string
  stem: string
  suffix: string
  icon: typeof CodeIcon
  read: () => Promise<Blob>
}

export function useExports(runtime: Runtime, model: Model | null, draft: Draft, rename?: string) {
  const stem = fileStem(draft.name)
  const files: ExportFile[] = []
  const service = runtime.files
  if (model && service) {
    for (const [format, label, icon] of formats)
      files.push({
        label,
        icon,
        stem,
        suffix: '.' + format,
        read: () => service.export(model.modelId, format),
      })
  }
  if (draft.script.trim())
    files.push({
      label: 'Script',
      icon: CodeIcon,
      stem,
      suffix: '.pgs',
      read: async () => new Blob([draft.script], { type: 'text/plain' }),
    })
  const id = draft.id
  if (id)
    files.push({
      label: 'Saved project',
      icon: Download04Icon,
      stem,
      suffix: '.pangrupa.json',
      read: async () => {
        const saved = await runtime.projects.export(id)
        const record = portable(rename ? { ...saved, name: rename } : saved)
        return new Blob([JSON.stringify(record)], { type: 'application/json' })
      },
    })
  const transfer = useMutation({
    mutationKey: ['export', model?.modelId, id],
    gcTime: 0,
    mutationFn: async (file: ExportFile) => download(await file.read(), file.stem + file.suffix),
  })
  return { files, transfer, stem }
}

export function FileLabel({ file }: { file: ExportFile }) {
  return (
    <>
      <Icon icon={file.icon} size={16} className="shrink-0" />
      <span className="min-w-0 flex-1 py-1 leading-4">
        {file.label}
        <span
          className="flex min-w-0 text-caption font-normal text-muted-foreground"
          title={file.stem + file.suffix}
        >
          <span className="truncate">{file.stem}</span>
          <span className="shrink-0 whitespace-nowrap">{file.suffix}</span>
        </span>
      </span>
    </>
  )
}
