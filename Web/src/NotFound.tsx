import { Link } from '@tanstack/react-router'
import { useSelector } from '@tanstack/react-store'
import { panel, panels } from './state'
import './not-found.css'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { Moon02Icon, Sun03Icon, ArrowLeft02Icon } from '@hugeicons/core-free-icons'
import { Emblem } from './Emblem'

function Four({ x }: { x: number }) {
  return (
    <g transform={`translate(${x} 24)`} strokeLinejoin="round" stroke="#795e49" strokeWidth="1.2">
      <path
        fill="#bc9374"
        d="M82 0l16-12v78l-16 12zM98 78l16-12v24l-16 12zM82 102l16-12v38l-16 12zM56 30l16-12v60H56z"
      />
      <path
        fill="#fff0e1"
        d="M0 78L44 0l16-12h38L82 0H44L0 78M82 78l16-12h16L98 78zM28 78l16-12h12v12z"
      />
      <path
        fill="url(#front)"
        fillRule="evenodd"
        d="M0 78L44 0H82V78H98V102H82V140H56V102H0ZM28 78H56V28Z"
      />
    </g>
  )
}
export function NotFound({ part = false }: { part?: boolean }) {
  const dark = useSelector(panels, (state) => state.dark)
  return (
    <main className={`missing-page ${dark ? 'dark' : ''}`}>
      <header>
        <Link to="/">
          <Emblem compact />
          Pangrupa
        </Link>
        <button
          aria-label={dark ? 'Light theme' : 'Dark theme'}
          onClick={() => panel({ dark: !dark })}
        >
          <Icon icon={dark ? Sun03Icon : Moon02Icon} size={18} />
        </button>
      </header>
      <section>
        <svg viewBox="0 0 370 194" role="img" aria-label="404">
          <defs>
            <linearGradient id="front" x2="0.3" y2="1">
              <stop stopColor="#fff2e5" />
              <stop offset="1" stopColor="#dfb89a" />
            </linearGradient>
          </defs>
          <g fill="var(--viewport-shadow)" style={{ filter: 'blur(6px)' }}>
            <ellipse cx="72" cy="166" rx="45" ry="6" />
            <ellipse cx="307" cy="166" rx="45" ry="6" />
          </g>
          <Four x={8} />
          <Four x={248} />
          <g stroke="var(--muted-foreground)" strokeLinecap="round" fill="none">
            <path
              opacity=".58"
              strokeDasharray="4 5"
              strokeWidth="1.5"
              d="M142 36L158 24C189 0 242 12 242 71V93Q242 126 225 140L209 152M211 39L227 27M226 94L242 82"
            />
            <path
              fill="var(--clay)"
              fillOpacity=".19"
              fillRule="evenodd"
              strokeWidth="2.4"
              strokeDasharray="8 4"
              d="M177 24Q226 24 226 83V105Q226 164 177 164Q128 164 128 105V83Q128 24 177 24ZM177 48Q154 48 154 83V105Q154 140 177 140Q200 140 200 105V83Q200 48 177 48Z"
            />
          </g>
        </svg>
        <h1>{part ? 'Part not found' : 'Page not found'}</h1>
        <p>
          {part
            ? 'Check the link or open Parts to see your available models.'
            : 'This address doesn’t match a page in Pangrupa. Check the link or go back to Parts.'}
        </p>
        <Link className="back" to="/">
          <Icon icon={ArrowLeft02Icon} size={17} />
          Return to Parts
        </Link>
      </section>
    </main>
  )
}
