export function ShutdownSwitch() {
  return (
    <svg viewBox="0 0 132 92" aria-hidden="true" className="mx-auto w-32">
      <g fill="none" stroke="currentColor" strokeWidth=".8" opacity=".28" strokeDasharray="3 3">
        <path d="M4 54 62 18 128 44 70 81Z M4 64 62 28 128 54 70 91Z M4 54v10m124-20v10M70 81v10" />
      </g>
      <g strokeLinejoin="round" strokeWidth="2">
        <path d="M24 44 60 21 108 40V56L72 79 24 60Z" fill="var(--clay)" stroke="var(--clay)" />
        <path d="M24 44 72 63V79L24 60Z" fill="var(--primary)" stroke="var(--primary)" />
        <path d="M24 44 60 21 108 40 72 63Z" fill="currentColor" stroke="currentColor" />
      </g>
      <g transform="matrix(.91 .36 -.72 .46 66 42)">
        <rect x="-22" y="-22" width="44" height="44" rx="7" fill="var(--background)" />
      </g>
      <path
        d="M35 31 63 14 97 27V42L69 59 35 46Z"
        fill="var(--clay)"
        stroke="var(--clay)"
        strokeLinejoin="round"
        strokeWidth="2"
      />
      <path d="M35 31 69 44V59L35 46Z" fill="var(--primary)" />
      <g transform="matrix(.91 .36 -.72 .46 66 28)">
        <rect x="-20" y="-20" width="40" height="40" rx="4" fill="currentColor" />
        <path
          d="M-6-8a10 10 0 1 0 12 0M0-12V0"
          fill="none"
          stroke="var(--background)"
          strokeWidth="3.6"
          strokeLinecap="round"
        />
      </g>
    </svg>
  )
}
