// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, it, vi } from 'vitest'
import type { Job } from './runtime'
import { TurnActivity } from './TurnActivity'

const job: Job = {
  jobId: 'one',
  projectId: 'test',
  message: 'Plate',
  state: 'running',
  sequence: 1,
  reply: '',
}

afterEach(() => {
  cleanup()
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

it('reflects reported activity without inferring a summary from a phase', () => {
  const { rerender } = render(<TurnActivity job={job} />)
  expect(screen.getByRole('status').textContent).toBe('Working')
  const thinking = { ...job, phase: 'Thinking' }
  rerender(<TurnActivity job={thinking} />)
  expect(screen.getByRole('status').textContent).toBe('Thinking')
  expect(screen.queryByRole('button')).toBeNull()
  const answering = { ...thinking, reply: 'OK' }
  rerender(<TurnActivity job={answering} />)
  expect(screen.getByRole('status').textContent).toBe('Responding')
  rerender(<TurnActivity job={{ ...answering, phase: 'Building' }} />)
  expect(screen.getByRole('status').textContent).toBe('Building')
})

it('uses job admission across steering and clears the clock and preview on replacement or stop', () => {
  vi.useFakeTimers()
  vi.stubGlobal(
    'ResizeObserver',
    class {
      observe() {}
      disconnect() {}
    },
  )
  const first = {
    ...job,
    startedAtMs: Date.now() - 59000,
    thinkingSummary: 'Checking the spacing.',
  }
  const { rerender } = render(<TurnActivity job={first} />)
  expect(screen.getByRole('timer').textContent).toBe('59s')
  fireEvent.click(screen.getByRole('button', { name: 'Thinking' }))
  const thinkingSummary = 'Checking the spacing.\n\nAllowing <4 mm> clearance.'
  const live = { ...first, thinkingSummary }
  rerender(<TurnActivity job={live} />)
  expect(screen.getByRole('button').getAttribute('aria-expanded')).toBe('true')
  expect(screen.getByRole('region').textContent).toBe(thinkingSummary)
  expect(screen.getByRole('region').getAttribute('aria-live')).toBe('off')
  act(() => vi.advanceTimersByTime(3000))
  const steered = {
    ...first,
    directions: [{ id: 'two', message: 'Add ribs' }],
    thinkingSummary: 'Sizing ribs.',
  }
  rerender(<TurnActivity job={steered} />)
  expect(screen.getByRole('timer').textContent).toBe('1m 02s')
  expect(screen.getByRole('button').getAttribute('aria-expanded')).toBe('false')
  expect(screen.getByRole('region').textContent).toBe('Sizing ribs.')
  rerender(<TurnActivity job={{ ...steered, reply: 'Done' }} />)
  expect(screen.getByRole('status').textContent).toBe('Responding')
  expect(screen.queryByRole('region')).toBeNull()
  const next = { ...first, jobId: 'new', startedAtMs: Date.now() }
  rerender(<TurnActivity job={next} action="Stopping" />)
  expect(screen.getByRole('timer').textContent).toBe('0s')
  expect(screen.getByRole('status').textContent).toBe('Stopping')
  expect(screen.queryByRole('region')).toBeNull()
  rerender(<TurnActivity job={{ ...next, state: 'cancelled' }} />)
  expect(screen.queryByRole('timer')).toBeNull()
  expect(vi.getTimerCount()).toBe(0)
})
