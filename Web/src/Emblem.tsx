export function Emblem({ compact = false }: { compact?: boolean }) {
  const size = compact ? 34 : 44
  return (
    <svg
      width={size}
      height={size}
      className={`shrink-0 bg-accent ${compact ? 'rounded-[9px]' : 'rounded-lg'}`}
      viewBox="0 0 256 256"
      aria-hidden="true"
    >
      <g transform="translate(28.2 25.6) scale(0.78)">
        {compact ? (
          <>
            <path
              fill="var(--accent-foreground)"
              fillRule="evenodd"
              d="M 96.4 184.7 L 130.8 204.6 L 130.8 126.5 L 202.8 168.1 L 202.8 84.9 L 96.4 23.5 Z M 129.1 103.1 L 172.3 128.1 L 172.3 91.0 L 129.1 66.0 Z"
            />
            <path
              fill="var(--accent-foreground)"
              opacity="0.72"
              d="M 81.4 176.1 L 53.2 192.4 L 53.2 48.4 L 81.4 32.1 Z"
            />
            <path fill="var(--clay)" d="M 81.4 193.4 L 115.8 213.2 L 87.5 229.5 L 53.2 209.7 Z" />
          </>
        ) : (
          <>
            <path
              fill="var(--accent-foreground)"
              fillRule="evenodd"
              d="M 96.9 183.8 L 130.7 203.4 L 130.7 126.5 L 201.7 167.4 L 201.7 85.5 L 96.9 25.1 Z M 130.7 101.3 L 168.9 123.3 L 168.9 93.1 L 130.7 71.1 Z"
            />
            <path
              fill="var(--accent-foreground)"
              opacity="0.72"
              d="M 84.9 176.9 L 54.3 194.5 L 54.3 49.6 L 84.9 32.0 Z"
            />
            <path fill="var(--clay)" d="M 84.9 190.8 L 118.7 210.3 L 88.2 227.9 L 54.3 208.4 Z" />
            <path
              fill="var(--clay)"
              d="M 142.7 147.3 L 189.7 174.4 L 159.1 192.0 L 142.7 182.6 Z"
            />
          </>
        )}
      </g>
    </svg>
  )
}
