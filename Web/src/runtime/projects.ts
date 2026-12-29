import type { Project, ProjectService } from './index'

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
  return {
    list: () =>
      run<Project[]>('readonly', (store, done) => {
        const all = store.getAll()
        all.onsuccess = () => done(all.result.sort((a, b) => b.updatedAt - a.updatedAt))
      }),
    read: (id) =>
      run<Project>('readonly', (store, done, fail) => {
        const read = store.get(id)
        read.onsuccess = () =>
          read.result ? done(read.result) : fail(new Error('Part not found.'))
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
          store.put(project)
          done(project)
        }
      }),
  }
}
