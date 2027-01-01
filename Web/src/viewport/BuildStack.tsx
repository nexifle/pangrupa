import { useId, type CSSProperties } from 'react'
export function BuildStack() {
  const id = useId()
  return (
    <svg
      className="build-stack"
      aria-hidden="true"
      width="176"
      height="152"
      viewBox="0 0 176 152"
      fill="none"
      strokeLinejoin="round"
    >
      <defs>
        <linearGradient id={`${id}-cap`} x2=".8" y2="1">
          <stop stopColor="#fff4df" />
          <stop offset="1" stopColor="#daa885" />
        </linearGradient>
        <linearGradient id={`${id}-edge`}>
          <stop stopColor="#ae7954" />
          <stop offset=".48" stopColor="#e7b389" />
          <stop offset=".5" stopColor="#936044" />
          <stop offset="1" stopColor="#b38967" />
        </linearGradient>
        <g id={`${id}-wafer`} stroke="#ffebd5" strokeWidth=".7">
          <path
            fill={`url(#${id}-edge)`}
            d="M-48 0V9Q-48 12 -43 14L-6 32Q0 35 6 32L43 14Q48 12 48 9V0Z"
          />
          <path
            fill={`url(#${id}-cap)`}
            fillRule="evenodd"
            d="M-44 -4L-6 -22Q0 -25 6 -22L44 -4Q52 0 44 4L6 23Q0 26 -6 23L-44 4Q-52 0 -44 -4ZM-17 0a17 8 0 1 0 34 0a17 8 0 1 0 -34 0"
          />
          <ellipse rx="17" ry="8" fill="#704932" stroke="#fff2df" />
          <path d="M-14 4Q0 -4 14 4Q0 12 -14 4" fill="#ac795a" stroke="none" />
        </g>
      </defs>
      <g transform="translate(88 98)">
        <path
          d="M-74 7 0 44 74 7 0 -30Z M-48 6v-66M48 6v-66M0 32v-66"
          stroke="currentColor"
          opacity=".32"
          strokeDasharray="3 4"
        />
        {[0, 1, 2].map((i) => (
          <g key={i} transform={`translate(0 ${-i * 14})`}>
            <use
              href={`#${id}-wafer`}
              style={
                { '--lift': `${-8 - i * 10}px`, animationDelay: `${i * 130}ms` } as CSSProperties
              }
            />
          </g>
        ))}
      </g>
    </svg>
  )
}
