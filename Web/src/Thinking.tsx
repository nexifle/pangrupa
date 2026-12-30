import { Fieldset } from '@base-ui/react/fieldset'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { AiBrain01Icon, GaugeIcon } from '@hugeicons/core-free-icons'
import {
  defaultReasoning,
  type Configuration,
  type ModelOption,
  type ModelSelection,
  type Reasoning,
} from './runtime'
import {
  canTurnOff,
  efforts,
  reasoningError,
  supportsReasoning,
  variant,
} from './runtime/reasoning'

export const effortLabel = {
  default: 'Default',
  low: 'Low',
  medium: 'Medium',
  high: 'High',
  xhigh: 'Extra high',
  max: 'Max',
}

export function reasoningValue(config: Configuration, agy: boolean) {
  if (agy) return variant(config.acpModelID).level
  if (!supportsReasoning(config)) return
  const { thinking = 'default', effort = 'default' } = config
  if (thinking === 'off') return 'off'
  if (effort === 'default') return thinking
  return thinking === 'on' || config.provider === 'acp' ? effort : 'custom'
}
export function reasoningLabel(config: Configuration, agy: boolean) {
  const value = reasoningValue(config, agy)
  return value && { ...effortLabel, off: 'Off', on: 'On', custom: 'Custom' }[value]
}
export function Thinking({
  config,
  disabled,
  agy,
  models,
  onChange,
  compact = false,
}: {
  config: Configuration
  disabled: boolean
  agy: boolean
  models: ModelOption[]
  onChange: (change: ModelSelection) => void
  compact?: boolean
}) {
  if (!supportsReasoning(config)) return null
  const { thinking = 'default', effort = 'default' } = config
  const choices = efforts(config, agy, models)
  const { base, level } = variant(config.acpModelID)
  const problem = reasoningError(config, agy)
  if (compact) {
    const value = reasoningValue(config, agy)
    if (!value) return null
    return (
      <>
        <label className="flex items-center gap-2 font-semibold">
          <Icon icon={AiBrain01Icon} size={16} aria-hidden />
          Reasoning
          <select
            className="field ml-auto w-36"
            value={value}
            disabled={disabled}
            onChange={(event) => {
              const next = event.target.value as Reasoning['effort'] | 'off' | 'on'
              if (next === 'default') return onChange(defaultReasoning)
              if (next === 'off' || next === 'on')
                return onChange({ thinking: next, effort: 'default' })
              onChange({
                thinking: config.provider === 'acp' && !agy && thinking !== 'on' ? 'default' : 'on',
                effort: next,
                ...(agy ? { acpModelID: `${base}-${next}` } : {}),
              })
            }}
          >
            {!agy && <option value="default">Default</option>}
            {!agy && canTurnOff(config) && <option value="off">Off</option>}
            {(!choices.length || value === 'on') && <option value="on">On</option>}
            {value === 'custom' && (
              <option disabled value="custom">
                Settings · {effortLabel[effort]}
              </option>
            )}
            {choices.map((choice) => (
              <option key={choice} value={choice}>
                {effortLabel[choice]}
              </option>
            ))}
          </select>
        </label>
        {problem ? (
          <p role="alert" className="text-xs">
            {problem}
          </p>
        ) : (
          config.provider === 'acp' &&
          !agy && <p className="text-xs text-muted-foreground">Support is checked when you send.</p>
        )}
      </>
    )
  }
  const note = agy
    ? !level
      ? 'The agent manages thinking and effort for this model.'
      : !models.length
        ? 'Fetch models to see other effort levels.'
        : ''
    : config.provider === 'acp'
      ? 'Support is checked when you send.'
      : !choices.length
        ? 'This model does not offer effort levels.'
        : 'Support depends on the selected model. Default leaves the choice to the provider.'
  return (
    <Fieldset.Root disabled={disabled} className="tile grid grid-cols-2 gap-x-3 gap-y-2">
      {(!agy || level) && (
        <>
          <label className="min-w-0 font-semibold">
            <span className="flex items-center gap-1.5">
              <Icon icon={AiBrain01Icon} size={15} aria-hidden />
              Thinking
            </span>
            <select
              className="field mt-1"
              disabled={disabled}
              value={thinking}
              onChange={(event) => {
                const next = event.target.value as Reasoning['thinking']
                onChange(
                  next === 'off' ? { thinking: next, effort: 'default' } : { thinking: next },
                )
              }}
            >
              <option value="default">Default</option>
              <option value="on">On</option>
              {!agy && canTurnOff(config) && <option value="off">Off</option>}
            </select>
          </label>
          <label className="min-w-0 font-semibold">
            <span className="flex items-center gap-1.5">
              <Icon icon={GaugeIcon} size={15} aria-hidden />
              Effort
            </span>
            <select
              className="field mt-1"
              value={effort}
              disabled={disabled || !choices.length || thinking === 'off'}
              onChange={(event) => {
                const next = event.target.value as Reasoning['effort']
                if (next === 'default') return onChange({ effort: next })
                const patch: ModelSelection = { effort: next }
                if (agy) patch.thinking = 'on'
                if (agy) patch.acpModelID = `${base}-${next}`
                onChange(patch)
              }}
            >
              <option value="default">
                {agy && level ? `Default · ${effortLabel[level]}` : 'Default'}
              </option>
              {choices.map((value) => (
                <option key={value} value={value}>
                  {effortLabel[value]}
                </option>
              ))}
            </select>
          </label>
        </>
      )}
      {problem ? (
        <p className="col-span-full text-xs" role="alert">
          {problem}{' '}
          <button
            type="button"
            disabled={disabled}
            className="font-semibold underline"
            onClick={() => onChange(defaultReasoning)}
          >
            Reset
          </button>
        </p>
      ) : (
        note && <p className="col-span-full text-xs text-muted-foreground">{note}</p>
      )}
    </Fieldset.Root>
  )
}
