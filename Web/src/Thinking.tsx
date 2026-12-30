import { Fieldset } from '@base-ui/react/fieldset'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { AiBrain01Icon, GaugeIcon } from '@hugeicons/core-free-icons'
import { Select } from './components/ui/select'
import {
  defaultReasoning,
  native,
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
  if (native && agy) return variant(config.acpModelID).level
  if (!supportsReasoning(config)) return
  const { thinking = 'default', effort = 'default' } = config
  if (thinking === 'off') return 'off'
  if (effort === 'default') return thinking
  return thinking === 'on' || (native && config.provider === 'acp') ? effort : 'custom'
}
export function reasoningLabel(config: Configuration, agy: boolean) {
  const value = reasoningValue(config, agy)
  return value && { ...effortLabel, off: 'Off', on: 'On', custom: 'Custom' }[value]
}
export function Thinking({
  config,
  disabled,
  usesVariants,
  models,
  onChange,
  compact = false,
}: {
  config: Configuration
  disabled: boolean
  usesVariants: boolean
  models: ModelOption[]
  onChange: (change: ModelSelection) => void
  compact?: boolean
}) {
  if (!supportsReasoning(config)) return null
  const agy = native && usesVariants
  const { thinking = 'default', effort = 'default' } = config
  const choices = efforts(config, agy, models)
  const effortItems = choices.map((value) => ({ value, label: effortLabel[value] }))
  const off = !agy && canTurnOff(config) ? [{ value: 'off' as const, label: 'Off' }] : []
  const { base, level } = native ? variant(config.acpModelID) : { base: '', level: undefined }
  const problem = reasoningError(config, agy)
  if (compact) {
    const value = reasoningValue(config, agy)
    if (!value) return null
    return (
      <>
        <Select<Reasoning['effort'] | Reasoning['thinking'] | 'custom'>
          compact
          side="top"
          label={
            <>
              <Icon icon={AiBrain01Icon} size={16} aria-hidden />
              Reasoning
            </>
          }
          value={value}
          disabled={disabled}
          items={[
            ...(!agy ? [{ value: 'default' as const, label: 'Default' }] : []),
            ...off,
            ...(!choices.length || value === 'on' ? [{ value: 'on' as const, label: 'On' }] : []),
            ...(value === 'custom'
              ? [
                  {
                    value: 'custom' as const,
                    label: `Settings · ${effortLabel[effort]}`,
                    disabled: true,
                  },
                ]
              : []),
            ...effortItems,
          ]}
          onChange={(next) => {
            if (next === 'custom') return
            if (next === 'default') return onChange(defaultReasoning)
            if (next === 'off' || next === 'on')
              return onChange({ thinking: next, effort: 'default' })
            onChange({
              thinking:
                native && config.provider === 'acp' && !agy && thinking !== 'on' ? 'default' : 'on',
              effort: next,
              ...(agy ? { acpModelID: `${base}-${next}` } : {}),
            })
          }}
        />
        {problem ? (
          <p role="alert" className="text-xs">
            {problem}
          </p>
        ) : (
          native &&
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
    : native && config.provider === 'acp'
      ? 'Support is checked when you send.'
      : !choices.length
        ? 'This model does not offer effort levels.'
        : 'Support depends on the selected model. Default leaves the choice to the provider.'
  return (
    <Fieldset.Root disabled={disabled} className="tile grid grid-cols-2 gap-x-3 gap-y-2">
      {(!agy || level) && (
        <>
          <Select<Reasoning['thinking']>
            label={
              <>
                <Icon icon={AiBrain01Icon} size={15} aria-hidden />
                Thinking
              </>
            }
            disabled={disabled}
            value={thinking}
            items={[{ value: 'default', label: 'Default' }, { value: 'on', label: 'On' }, ...off]}
            onChange={(next) =>
              onChange(next === 'off' ? { thinking: next, effort: 'default' } : { thinking: next })
            }
          />
          <Select<Reasoning['effort']>
            label={
              <>
                <Icon icon={GaugeIcon} size={15} aria-hidden />
                Effort
              </>
            }
            value={effort}
            disabled={disabled || !choices.length || thinking === 'off'}
            items={[
              {
                value: 'default',
                label: agy && level ? `Default · ${effortLabel[level]}` : 'Default',
              },
              ...effortItems,
            ]}
            onChange={(next) => {
              if (next === 'default') return onChange({ effort: next })
              const patch: ModelSelection = { effort: next }
              if (agy) patch.thinking = 'on'
              if (native && agy) patch.acpModelID = `${base}-${next}`
              onChange(patch)
            }}
          />
        </>
      )}
      {problem ? (
        <p className="col-span-full text-xs" role="alert">
          {problem}{' '}
          <button
            type="button"
            disabled={disabled}
            className="text-action font-semibold underline"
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
