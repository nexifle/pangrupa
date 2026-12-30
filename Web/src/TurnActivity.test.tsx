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

it('shows only live update counts beside the timer without announcing each chunk', () => {
  vi.useFakeTimers()
  const live = { ...job, startedAtMs: Date.now(), thinkingUpdates: 1 }
  const { rerender } = render(<TurnActivity job={live} />)
  expect(screen.getByRole('status').textContent).toBe('Thinking')
  expect(screen.getByText('1 update')).toBeTruthy()
  expect(screen.queryByRole('button')).toBeNull()
  expect(screen.queryByRole('region')).toBeNull()
  act(() => vi.advanceTimersByTime(2000))
  rerender(<TurnActivity job={{ ...live, phase: 'Repairing', thinkingUpdates: 5 }} />)
  expect(screen.getByRole('status').textContent).toBe('Repairing')
  expect(screen.getByRole('timer').textContent).toBe('2s')
  expect(screen.getByText('5 updates')).toBeTruthy()
  for (const action of ['Stopping', 'Sending instruction'] as const) {
    rerender(<TurnActivity job={live} action={action} />)
    expect(screen.getByRole('status').textContent).toBe(action)
    expect(screen.queryByText(/update/)).toBeNull()
  }
  rerender(<TurnActivity job={{ ...live, reply: 'OK' }} />)
  expect(screen.getByRole('status').textContent).toBe('Responding')
  expect(screen.queryByText(/update/)).toBeNull()
  rerender(<TurnActivity job={{ ...live, thinkingUpdates: 0 }} />)
  expect(screen.getByRole('status').textContent).toBe('Working')
  expect(screen.queryByText(/update/)).toBeNull()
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
    thinkingUpdates: 3,
    thinkingSummary: 'Checking the spacing.',
  }
  const { rerender } = render(<TurnActivity job={first} />)
  expect(screen.getByRole('timer').textContent).toBe('59s')
  fireEvent.click(screen.getByRole('button', { name: 'Thinking' }))
  expect(screen.queryByText(/update/)).toBeNull()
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
  const next = { ...first, jobId: 'new', startedAtMs: Date.now() }
  rerender(<TurnActivity job={next} action="Stopping" />)
  expect(screen.getByRole('timer').textContent).toBe('0s')
  expect(screen.getByRole('status').textContent).toBe('Stopping')
  expect(screen.queryByRole('region')).toBeNull()
  rerender(<TurnActivity job={{ ...next, state: 'cancelled' }} />)
  expect(screen.queryByRole('timer')).toBeNull()
  expect(vi.getTimerCount()).toBe(0)
})
