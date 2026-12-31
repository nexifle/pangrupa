import type { Archive, Message } from './index'
import base from '../../../Sources/PangrupaCore/Resources/Prompts/Base.md?raw'
import correction from '../../../Contracts/turn/Repair.md?raw'
import truncated from '../../../Contracts/turn/Truncated.md?raw'

// The same files embedded in the Local binary. Never fetch prompt material
// (including URLs mentioned in the project) during a turn.
const skills = import.meta.glob<string>('../../../Sources/PangrupaCore/Resources/Skills/*.md', {
  query: '?raw',
  import: 'default',
  eager: true,
})
const parts = Object.keys(skills)
  .sort()
  .map((path) => skills[path].trim())
  .filter(Boolean)
export const system =
  base.trim() +
  (parts.length
    ? '\n\n# Pangrupa modelling skills (maintained as markdown under Resources/Skills)\n\n' +
      parts.join('\n\n---\n\n') +
      '\n'
    : '')

const segmenter = new Intl.Segmenter()
export function prefix(text: string, limit: number) {
  if (text.length <= limit) return text
  let count = 0
  for (const { index } of segmenter.segment(text))
    if (count++ === limit) return text.slice(0, index)
  return text
}

// Keep this linear even for imported messages with many unterminated fences.
function elide(text: string) {
  let out = ''
  let cursor = 0
  for (;;) {
    const open = text.indexOf('```', cursor)
    const newline = open < 0 ? -1 : text.indexOf('\n', open + 3)
    const close = newline < 0 ? -1 : text.indexOf('```', newline + 1)
    if (close < 0) return (out + text.slice(cursor)).trim()
    out += text.slice(cursor, open) + '[earlier code elided]'
    cursor = close + 3
  }
}
// Jobs.swift rebuilds complete pairs only. JournalStore strips all but the
// latest assistant's code and never replays old attachments or diagnostics.
export function context({ messages, script, references }: Archive, prompt: string) {
  const history: Message[] = []
  let user: string | undefined
  for (const { role, text } of messages.slice(-20)) {
    if (role === 'user') user = text
    else if (user !== undefined) {
      history.push({ role: 'user', text: prefix(user, 8000) }, { role, text })
      user = undefined
    }
  }
  for (const [i, row] of history.entries()) {
    if (row.role !== 'assistant') continue
    if (i < history.length - 1) row.text = elide(row.text)
    row.text = prefix(row.text, 8000)
  }
  if (script) prompt += '\n\nCurrent project script:\n```pgs\n' + script + '\n```'
  for (const file of references.slice(-4)) {
    if (file.mime !== 'text/plain') continue
    const bytes = Uint8Array.from(atob(file.data).slice(0, 16000), (c) => c.charCodeAt(0))
    prompt += '\n\nReference data:\n' + new TextDecoder().decode(bytes)
  }
  return { history, prompt: prompt.trim() }
}

function block(content: string) {
  const match = /^[ \t]*([a-z0-9_+-]+)[ \t]*(?:\r?\n|\r|$)/i.exec(content)
  return { tag: match?.[1].toLowerCase(), body: content.slice(match?.[0].length ?? 0).trim() }
}

// CodeGen pairs fences left-to-right. Last nonempty block in the highest
// priority group wins, including when a later block is incomplete.
export function extract(reply: string, length: boolean) {
  const sections = reply.split('```')
  const candidates: string[] = []
  for (let i = 1; i + 1 < sections.length; i += 2) {
    const { tag, body } = block(sections[i])
    if (body)
      candidates[!tag ? 0 : ['pgs', 'pangrupa', 'swift', 'text'].includes(tag) ? 2 : 1] = body
  }
  return {
    code: candidates.at(-1),
    partial: sections.length > 1 ? block(sections.at(-1)!).body || undefined : undefined,
    truncated: length || sections.length % 2 === 0,
  }
}

export function repair(code: string, error: string) {
  const tail =
    error.length > 2000
      ? Array.from(segmenter.segment(error), (s) => s.segment)
          .slice(-2000)
          .join('')
      : error
  // Single pass: neither a diagnostic nor a script is itself a template.
  return correction.trim().replace(/{{(code|tail)}}/g, (_, key) => (key === 'code' ? code : tail))
}
export function complete(partial?: string) {
  return truncated
    .trim()
    .replace('{{partialBlock}}', () =>
      partial ? 'What you managed to output:\n```pgs\n' + partial + '\n```\n\n' : '',
    )
}
