import './persistence/offline'
import { start } from './start'
import { webRuntime } from './runtime/web'
start(webRuntime())
