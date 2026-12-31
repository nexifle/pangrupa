import { openLocal } from './localHistory'
import { start } from './start'

openLocal().then(
  ({ runtime, history }) => start(runtime, history),
  () => {
    document.querySelector('#root')!.textContent =
      'Session unavailable. Copy the full link from an open Pangrupa tab or reopen Pangrupa.'
  },
)
