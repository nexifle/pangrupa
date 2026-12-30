import { useEffect, useState } from 'react'

function relative(timestamp: number, now: number) {
  const minutes = Math.floor((now - timestamp) / 60000)
  if (minutes < 1) return 'Just now'
  if (minutes < 60) return `${minutes} min ago`
  if (minutes < 1440) return `${Math.floor(minutes / 60)} hr ago`
  if (minutes < 2880) return 'Yesterday'
  return `${Math.floor(minutes / 1440)} days ago`
}

export function RelativeTime({ timestamp }: { timestamp: number }) {
  const [now, setNow] = useState(Date.now)
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 60000)
    return () => clearInterval(timer)
  }, [])
  const date = new Date(timestamp)
  if (!Number.isFinite(date.getTime())) return null
  return (
    <time dateTime={date.toISOString()} title={date.toLocaleString()}>
      {relative(timestamp, now)}
    </time>
  )
}
