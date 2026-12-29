export function Emblem({ size = 44 }: { size?: number }) {
  return (
    <svg
      width={size}
      height={size}
      className="rounded-lg bg-accent"
      viewBox="0 0 100 100"
      aria-hidden="true"
    >
      <path fill="var(--clay)" d="M50 17 80 33.5 50 50 20 33.5Z" />
      <path fill="var(--accent-foreground)" d="M20 33.5 50 50 50 83 20 66.5Z" />
      <path fill="var(--accent-foreground)" opacity=".58" d="M50 50 80 33.5 80 66.5 50 83Z" />
    </svg>
  )
}
