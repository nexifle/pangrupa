import type { Archive, Project, ProjectService } from './index'

type Record = Project & Partial<Pick<Archive, 'messages' | 'references'>>
function project({ id, updatedAt, name, script, schemaVersion }: Record): Project {
  return { id, updatedAt, name, script, schemaVersion }
}

// Resolve writes only on transaction commit, including quota/abort failures.
export function browserProjects(): ProjectService {
  function run<T>(
    mode: IDBTransactionMode,
    work: (store: IDBObjectStore, done: (result: T) => void, fail: (error: Error) => void) => void,
  ) {
    return new Promise<T>((resolve, reject) => {
      const open = indexedDB.open('pangrupa', 1)
      open.onupgradeneeded = () => open.result.createObjectStore('projects', { keyPath: 'id' })
      open.onerror = () => reject(open.error)
      open.onsuccess = () => {
        const db = open.result
        const transaction = db.transaction('projects', mode)
        db.close()
        let value: T
        transaction.oncomplete = () => resolve(value)
        transaction.onabort = () => reject(transaction.error)
        work(transaction.objectStore('projects'), (result) => (value = result), reject)
      }
    })
  }
  function read(id: string) {
    return run<Record>('readonly', (store, done, fail) => {
      const result = store.get(id)
      result.onsuccess = () =>
        result.result ? done(result.result) : fail(new Error('Part not found.'))
    })
  }
  return {
    list: () =>
      run<Project[]>('readonly', (store, done) => {
        const all = store.getAll()
        all.onsuccess = () =>
          done(all.result.map(project).sort((a, b) => b.updatedAt - a.updatedAt))
      }),
    read: async (id) => project(await read(id)),
    async history(id) {
      const { messages = [], references = [] } = await read(id)
      return { messages, references }
    },
    async export(id) {
      const { schemaVersion, name, script, messages = [], references = [] } = await read(id)
      return { schemaVersion, name, script, messages, references }
    },
    import: (archive) =>
      run<Project>('readwrite', (store, done) => {
        const record = { ...archive, id: crypto.randomUUID(), updatedAt: Date.now() }
        store.add(record)
        done(project(record))
      }),
    save: (draft) =>
      run<Project>('readwrite', (store, done, fail) => {
        const id = draft.id ?? crypto.randomUUID()
        const previous = store.get(id)
        previous.onsuccess = () => {
          if (previous.result?.updatedAt !== draft.updatedAt) {
            fail(new Error('Part changed in another tab. Reload before saving.'))
            return
          }
          const updatedAt = Math.max(Date.now(), (draft.updatedAt ?? 0) + 1)
          const project: Project = { ...draft, id, updatedAt, schemaVersion: 1 }
          store.put({ ...previous.result, ...project })
          done(project)
        }
      }),
  }
}
