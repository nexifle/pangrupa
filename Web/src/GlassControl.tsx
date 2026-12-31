import type { CSSProperties } from 'react'
import { useSelector } from '@tanstack/react-store'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  Copy01Icon,
  Moon02Icon,
  MoreHorizontalIcon,
  Search01Icon,
  Sun03Icon,
  Upload01Icon,
} from '@hugeicons/core-free-icons'
import { defaultGlass, glassLabel, glassPresets, panel, panels } from './state'

function PreviewBackdrop({ dark }: { dark: boolean }) {
  return (
    <svg
      aria-hidden="true"
      viewBox="0 0 360 112"
      preserveAspectRatio="xMidYMid slice"
      className="pointer-events-none absolute inset-0 h-full w-full"
    >
      <defs>
        <linearGradient id="glass-sky" x1="0" y1="0" x2="0.4" y2="1">
          {dark ? (
            <>
              <stop offset="0%" stopColor="#1b2432" />
              <stop offset="48%" stopColor="#322c30" />
              <stop offset="100%" stopColor="#181515" />
            </>
          ) : (
            <>
              <stop offset="0%" stopColor="#bcd6ec" />
              <stop offset="48%" stopColor="#e9e2db" />
              <stop offset="100%" stopColor="#c9b4a2" />
            </>
          )}
        </linearGradient>
        <radialGradient id="glass-sun" cx="0.72" cy="0.22" r="0.52">
          <stop
            offset="0%"
            stopColor={dark ? '#e5b892' : '#fff8ee'}
            stopOpacity={dark ? 0.5 : 0.9}
          />
          <stop
            offset="45%"
            stopColor={dark ? '#ab886d' : '#f2dcc4'}
            stopOpacity={dark ? 0.16 : 0.42}
          />
          <stop offset="100%" stopColor={dark ? '#1b2432' : '#bcd6ec'} stopOpacity="0" />
        </radialGradient>
        <linearGradient id="glass-arch-a" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0%" stopColor={dark ? '#d6c0b3' : '#f4eae1'} />
          <stop offset="100%" stopColor={dark ? '#6d5443' : '#ab886d'} />
        </linearGradient>
        <linearGradient id="glass-arch-b" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor={dark ? '#3f536e' : '#738aab'} />
          <stop offset="100%" stopColor={dark ? '#1c2430' : '#4a5f7d'} />
        </linearGradient>
      </defs>
      <rect width="360" height="112" fill="url(#glass-sky)" />
      <rect width="360" height="112" fill="url(#glass-sun)" />
      {/* Subtle architectural perspective grid */}
      <g
        stroke={dark ? '#d6c0b3' : '#493628'}
        strokeOpacity={dark ? 0.14 : 0.12}
        strokeWidth="0.75"
      >
        <path d="M0 78h360M0 90h360M0 102h360" />
        <path d="M40 112L120 62M110 112L155 62M180 112V62M250 112L205 62M320 112L240 62" />
      </g>
      {/* Curved studio pavilion / architectural rings behind the floating pills */}
      <path
        d="M-20 82 C60 28 145 14 235 42 C292 60 330 48 380 26 L380 112 L-20 112 Z"
        fill={dark ? '#2b2421' : '#85967d'}
        fillOpacity={dark ? 0.92 : 0.34}
      />
      <path
        d="M192 100 C212 36 254 8 318 8 L372 8 L372 30 C306 30 272 52 252 100 Z"
        fill="url(#glass-arch-a)"
      />
      <path
        d="M226 100 C244 48 278 24 334 24 L372 24 L372 44 C318 44 290 62 272 100 Z"
        fill="url(#glass-arch-b)"
        fillOpacity="0.88"
      />
      <path
        d="M258 100 C272 60 302 40 350 40 L372 40 L372 56 C328 56 304 72 290 100 Z"
        fill="url(#glass-arch-a)"
        fillOpacity="0.92"
      />
      {/* Left-side sunlit foliage / studio silhouette for crisp refraction contrast */}
      <circle cx="52" cy="54" r="34" fill={dark ? '#2e473f' : '#4a7a48'} fillOpacity="0.7" />
      <circle cx="92" cy="68" r="28" fill={dark ? '#3c5749' : '#638f4d'} fillOpacity="0.65" />
      <circle cx="18" cy="74" r="30" fill={dark ? '#23352f' : '#3a663c'} fillOpacity="0.78" />
    </svg>
  )
}

function GlassIcon({ filled }: { filled: boolean }) {
  return (
    <svg
      aria-hidden="true"
      width="18"
      height="18"
      viewBox="0 0 20 20"
      fill="none"
      className="shrink-0"
    >
      <rect
        x="2.5"
        y="3.5"
        width="10.5"
        height="9"
        rx="3"
        stroke="currentColor"
        strokeWidth="1.4"
        fill={filled ? 'currentColor' : 'none'}
        fillOpacity={filled ? 0.35 : 0}
      />
      <rect
        x="7"
        y="7.5"
        width="10.5"
        height="9"
        rx="3"
        stroke="currentColor"
        strokeWidth="1.4"
        fill={filled ? 'currentColor' : 'var(--sidebar)'}
        fillOpacity={filled ? 0.85 : 0.72}
      />
    </svg>
  )
}

export function GlassControl() {
  const dark = useSelector(panels, (s) => s.dark)
  const glass = useSelector(panels, (s) => s.glass)
  const label = glassLabel(glass)
  const sliderStyle = {
    '--control-value': glass,
    '--attr-min': 0,
    '--attr-max': 100,
  } as CSSProperties

  return (
    <section aria-labelledby="appearance-heading" className="flex min-w-0 flex-col gap-2">
      <div className="flex items-center justify-between gap-2">
        <h2 id="appearance-heading" className="label">
          Appearance
        </h2>
        <div role="group" aria-label="Theme" className="flex rounded-lg bg-track p-0.5">
          {(
            [
              { value: false, text: 'Light', icon: Sun03Icon },
              { value: true, text: 'Dark', icon: Moon02Icon },
            ] as const
          ).map((item) => (
            <button
              key={item.text}
              type="button"
              aria-pressed={dark === item.value}
              className="flex min-h-6 items-center gap-1 rounded-md px-2 text-xs font-semibold aria-pressed:bg-accent aria-pressed:text-on-accent"
              onClick={() => panel({ dark: item.value })}
            >
              <Icon icon={item.icon} size={13} aria-hidden="true" />
              {item.text}
            </button>
          ))}
        </div>
      </div>
      <div className="tile grid gap-2.5">
        <div className="flex items-center justify-between gap-2">
          <label htmlFor="liquid-glass-strength" className="font-semibold">
            Liquid Glass
          </label>
          <div className="flex items-center gap-2 text-xs">
            <span className="text-muted-foreground tabular-nums">
              {label} · {glass}%
            </span>
            {glass !== defaultGlass && (
              <button
                type="button"
                className="text-action font-semibold text-ink"
                onClick={() => panel({ glass: defaultGlass })}
              >
                Reset
              </button>
            )}
          </div>
        </div>
        <div className="glass-preview relative h-28 overflow-hidden rounded-xl border border-line select-none">
          <PreviewBackdrop dark={dark} />
          <div
            aria-hidden="true"
            className="pointer-events-none absolute inset-x-2.5 top-2.5 flex items-center gap-1.5 text-foreground"
          >
            <div className="capsule h-8 gap-1.5 px-2.5">
              <Icon icon={Upload01Icon} size={14} />
              <Icon icon={MoreHorizontalIcon} size={14} />
            </div>
            <div className="capsule grid size-8 place-items-center p-0!">
              <Icon icon={Copy01Icon} size={14} />
            </div>
            <div className="capsule h-8 min-w-0 flex-1 gap-1.5 px-2.5 text-xs font-semibold">
              <Icon icon={Search01Icon} size={13} />
              <span className="truncate">Search</span>
            </div>
          </div>
          <div
            aria-hidden="true"
            className={`pointer-events-none absolute inset-x-0 bottom-0 flex items-center justify-between px-3 py-1.5 text-xs font-semibold ${
              dark ? 'bg-black/62 text-[#efeced]' : 'bg-[#fffdfd]/78 text-[#493628]'
            }`}
          >
            <span>Pangrupa Studio</span>
            <span className="opacity-75">{dark ? 'Dark' : 'Light'}</span>
          </div>
        </div>
        <div className="flex items-center gap-2">
          <button
            type="button"
            aria-label="Clear glass"
            title="Clear glass"
            className="grid size-6 shrink-0 place-items-center rounded-md text-muted-foreground hover:bg-selection hover:text-foreground"
            onClick={() => panel({ glass: 0 })}
          >
            <GlassIcon filled={false} />
          </button>
          <input
            id="liquid-glass-strength"
            type="range"
            className="glass-slider flex-1"
            min={0}
            max={100}
            step={1}
            value={glass}
            aria-valuetext={`${glass}%, ${label}`}
            style={sliderStyle}
            onChange={(event) => panel({ glass: event.currentTarget.valueAsNumber })}
          />
          <button
            type="button"
            aria-label="Tinted glass"
            title="Tinted glass"
            className="grid size-6 shrink-0 place-items-center rounded-md text-muted-foreground hover:bg-selection hover:text-foreground"
            onClick={() => panel({ glass: 100 })}
          >
            <GlassIcon filled />
          </button>
        </div>
        <div role="group" aria-label="Glass presets" className="grid grid-cols-4 gap-1 px-6">
          {glassPresets.map((preset) => {
            const active = label === preset.label
            return (
              <button
                key={preset.label}
                type="button"
                aria-pressed={active}
                onClick={() => panel({ glass: preset.value })}
                className={`flex flex-col items-center gap-0.5 rounded-md py-0.5 text-xs transition-colors ${
                  active
                    ? 'font-semibold text-foreground'
                    : 'text-muted-foreground hover:text-foreground'
                }`}
              >
                <span
                  aria-hidden="true"
                  className={`size-1 rounded-full ${active ? 'bg-clay' : 'bg-border'}`}
                />
                {preset.label}
              </button>
            )
          })}
        </div>
      </div>
    </section>
  )
}
