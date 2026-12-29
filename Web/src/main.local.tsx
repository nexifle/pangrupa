import { start } from './start'
import { localRuntime } from './runtime/local'

const code = new URLSearchParams(location.hash.slice(1)).get('code')
if (code) history.replaceState(null, '', location.pathname + '#/')
localRuntime(code ?? undefined).then(start, () => {
  document.querySelector('#root')!.textContent =
    'Session unavailable. Reopen Pangrupa from the local launcher.'
})
