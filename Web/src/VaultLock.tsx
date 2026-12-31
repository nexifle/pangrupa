export function VaultLock() {
  return (
    <svg aria-hidden="true" viewBox="0 0 112 92" className="mx-auto h-23 w-28">
      <g fill="none" stroke="currentColor" strokeWidth=".8" opacity=".24" strokeDasharray="3 3">
        <path d="M6 62 46 38 106 56 66 80Z M6 72 46 48 106 66 66 90Z" />
        <path d="M6 62v10m100-16v10M66 80v10" />
      </g>
      <g strokeLinejoin="round" strokeWidth="2">
        <path d="M26 35 46 23 86 35V75L66 87 26 75Z" fill="var(--clay)" stroke="var(--clay)" />
        <path
          d="M26 35 46 23 86 35 66 47Z"
          fill="var(--primary)"
          stroke="var(--primary)"
          className="brightness-150 dark:brightness-100"
        />
        <path d="M26 35 66 47V87L26 75Z" fill="currentColor" stroke="currentColor" />
      </g>
      {/* Project the bow and keyhole parallel to the front face. */}
      <g transform="matrix(1 .3 0 1 56 35)">
        <g fill="none" strokeWidth="7" strokeLinecap="round">
          <path
            d="M-12 0V-11a12 12 0 0 1 24 0V0"
            stroke="var(--clay)"
            transform="translate(2 -2)"
          />
          <path d="M-12 0V-11a12 12 0 0 1 24 0V0" stroke="currentColor" />
        </g>
        <path
          d="M-13.5 -5v-6a13.5 13.5 0 0 1 24-8.5"
          fill="none"
          stroke="var(--background)"
          opacity=".38"
        />
        <path d="M-11.8 31a5 5 0 1 1 3.6 0l1 7h-5.6Z" fill="var(--background)" />
      </g>
    </svg>
  )
}
