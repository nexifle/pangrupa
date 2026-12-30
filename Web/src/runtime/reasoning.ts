import type { Configuration, ModelOption, Reasoning } from './index'
import { native } from './index'

type Effort = Reasoning['effort']
const levels: Effort[] = ['low', 'medium', 'high', 'xhigh']
export function variant(id = '') {
  const level = levels.find((value) => id.endsWith(`-${value}`))
  return { level, base: level ? id.slice(0, -level.length - 1) : id }
}

// Only hide controls for known non-reasoning families. Private aliases are opaque.
export function supportsReasoning(config: Configuration) {
  if (native && config.provider === 'acp') return true
  return !routes(config).some((name) =>
    /^(?:gpt-4(?:\.1|o|\.5)?|gpt-3\.5|chatgpt-4o|claude-(?:instant|2|3(?:-5)?-(?:sonnet|haiku|opus)))(?:-|$)/i.test(
      name,
    ),
  )
}
export function normalizeReasoning(config: Configuration): Reasoning {
  if (!supportsReasoning(config)) return { thinking: 'default', effort: 'default' }
  const { thinking = 'default', effort = 'default' } = config
  if (thinking === 'off')
    return { thinking: canTurnOff(config) ? 'off' : 'default', effort: 'default' }
  return { thinking, effort: efforts(config, false, []).includes(effort) ? effort : 'default' }
}

export function canTurnOff(config: Configuration) {
  return !routes(config).some((name) =>
    /^(?:o[134]|gpt-5(?:-(?:mini|nano|pro|codex|20\d+))?)(?:$|-)/i.test(name),
  )
}
// Match the Local provider validation for both the main and optional vision routes.
export function manual(model: string) {
  return /^claude-(3-7-sonnet|opus-4-1|(opus|sonnet|haiku)-4-5|(opus|sonnet)-4($|-20))/.test(model)
}
function routes(config: Configuration) {
  return [config.model, config.visionModel].map((model) => model.trim()).filter(Boolean)
}
export function efforts(config: Configuration, agy: boolean, models: ModelOption[]): Effort[] {
  if (native && agy) {
    const { base, level } = variant(config.acpModelID)
    if (!level) return []
    return levels.filter(
      (value) => value === level || models.some(({ id }) => id === `${base}-${value}`),
    )
  }
  if (config.provider === 'anthropic') {
    const names = routes(config)
    if (names.some((model) => manual(model) && !model.startsWith('claude-opus-4-5'))) return []
    if (names.some(manual)) return ['low', 'medium', 'high']
    if (names.some((model) => /^claude-(opus|sonnet)-4-6/.test(model)))
      return ['low', 'medium', 'high', 'max']
    return [...levels, 'max']
  }
  if (native && config.provider === 'acp') return [...levels, 'max']
  if (routes(config).some((model) => /^(?:o[134]|gpt-5(?:\.1)?)(?:-|$)/i.test(model)))
    return ['low', 'medium', 'high']
  return levels
}
export function reasoningError(config: Configuration, agy: boolean): string | undefined {
  const { thinking = 'default', effort = 'default' } = config
  if (!['default', 'on', 'off'].includes(thinking)) return 'Choose a valid thinking mode.'
  if (thinking === 'off' && effort !== 'default') return 'Reset effort before turning thinking off.'
  if (
    native &&
    agy &&
    (thinking === 'off' || (thinking === 'on' && !variant(config.acpModelID).level))
  )
    return 'Choose an agent model with a thinking level.'
  if (effort !== 'default' && !efforts(config, agy, []).includes(effort))
    return 'Choose a supported effort level for this model.'
  if (
    config.provider === 'anthropic' &&
    thinking === 'on' &&
    routes(config).some(manual) &&
    (config.limits?.maxTokens ?? Infinity) <= 1024
  )
    return 'This Claude model needs more than 1,024 output tokens for thinking.'
}
