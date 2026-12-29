import type { Archive, Attachment, Message } from './index'

const MiB = 1024 * 1024
const validName = (value: string) =>
  typeof value === 'string' && !!value.trim() && new TextEncoder().encode(value).length <= 512
function invalid(): never {
  throw new Error('Invalid or unsupported Pangrupa project.')
}
function attachment({ name, mime, data }: Attachment): Attachment {
  if (
    !validName(name) ||
    /[/\\]/.test(name) ||
    name.includes('\0') ||
    !['image/png', 'image/jpeg', 'image/webp', 'model/stl', 'text/plain'].includes(mime) ||
    typeof data !== 'string'
  )
    invalid()
  if (data) atob(data)
  return { name, mime, data }
}
function message({ role, text, attachments = [] }: Message): Message {
  if (
    (role !== 'user' && role !== 'assistant') ||
    typeof text !== 'string' ||
    attachments.length > 16 ||
    new TextEncoder().encode(text).length > 512 * 1024
  )
    invalid()
  return { role, text, attachments: attachments.map(attachment) }
}
// Reconstruct the portable fields on both sides. Never copy a source ID, job,
// provider config or arbitrary extension into another workspace.
export function portable({ schemaVersion, name, script, messages, references }: Archive): Archive {
  if (
    schemaVersion !== 1 ||
    !validName(name) ||
    Array.from(new Intl.Segmenter().segment(name.trim())).length > 128 ||
    references.length > 2000 ||
    typeof script !== 'string' ||
    new TextEncoder().encode(script).length > 80000 ||
    messages.length > 2000
  )
    invalid()
  return {
    schemaVersion,
    name,
    script,
    messages: messages.map(message),
    references: references.map(attachment),
  }
}
export async function readArchive(file: File) {
  if (file.size > 64 * MiB) throw new Error('Project files must be 64 MB or smaller.')
  try {
    return portable(JSON.parse(await file.text()))
  } catch {
    invalid()
  }
}
export async function attachments(files: File[]): Promise<Attachment[]> {
  if (files.some((file) => !file.size)) throw new Error('Choose a non-empty attachment.')
  const images = files.filter((file) => !file.name.toLowerCase().endsWith('.stl'))
  if (
    images.length > 3 ||
    images.some(
      (file) =>
        !['image/png', 'image/jpeg', 'image/webp'].includes(file.type) || file.size > 4 * MiB,
    ) ||
    images.reduce((sum, file) => sum + file.size, 0) > 8 * MiB
  )
    throw new Error('Choose up to three PNG, JPEG or WebP images (4 MB each, 8 MB total).')
  if (files.length - images.length > 1 || files.some((file) => file.size > 20 * MiB))
    throw new Error('Choose one STL up to 20 MB.')
  return Promise.all(
    files.map(
      (file) =>
        new Promise<Attachment>((resolve, reject) => {
          const reader = new FileReader()
          reader.onload = () =>
            resolve({
              name: file.name,
              mime: images.includes(file) ? file.type : 'model/stl',
              data: String(reader.result).split(',')[1],
            })
          reader.onerror = () => reject(new Error('Cannot read attachment.'))
          reader.readAsDataURL(file)
        }),
    ),
  )
}
