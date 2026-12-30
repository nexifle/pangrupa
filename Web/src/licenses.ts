import data from 'virtual:pangrupa-licenses?raw'

export const licenses: { name: string; license: string; text: string; version?: string }[] =
  JSON.parse(data)
