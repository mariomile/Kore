import { describe, expect, it } from 'vitest'

import { onTopic, topicWords } from './topic'

/** The words of a topic; those that stand for every longer word with a `*`. */
function wordsOf(topic: string): string[] {
  return topicWords(topic).map(({ text, endings }) => (endings === null ? `${text}*` : text))
}

function found(topic: string, items: readonly string[], half = false): string[] {
  return onTopic(items, (item) => item, topicWords(topic), { half }).map(({ item, isPartial }) =>
    isPartial ? `${item} ~` : item,
  )
}

describe('topicWords', () => {
  it('keeps the words that tell the subject, without number, case or accents', () => {
    expect(wordsOf('I primi CLIENTI della startup')).toEqual(['prim', 'client*', 'startup*'])
    expect(wordsOf('Strategies, boxes, a status')).toEqual(['strateg*', 'box', 'status*'])
    expect(wordsOf('Laghi e città')).toEqual(['lag', 'citt'])
    expect(wordsOf('phase 2 of the AI')).toEqual(['phas', '2', 'ai'])
  })

  it('takes a word and its plural for one, and the first words of a long text', () => {
    expect(wordsOf('cliente clienti')).toEqual(['client*'])
    const text = Array.from({ length: 40 }, (_, index) => `word${index}`).join(' ')
    expect(wordsOf(text)).toHaveLength(16)
  })

  it('takes small words when there is nothing else', () => {
    expect(wordsOf('di con')).toEqual(['di', 'con'])
    expect(wordsOf(' ,.! ')).toEqual([])
  })
})

describe('onTopic', () => {
  it('takes what holds every word, whatever its number', () => {
    expect(found('primi clienti', ['Il primo cliente paga', 'I clienti', 'Primati'])).toEqual([
      'Il primo cliente paga',
    ])
    expect(found('apps', ['The app', 'Apple pie'])).toEqual(['The app'])
  })

  it('takes what holds over half of the words only when few hold them all', () => {
    const some = 'price for a customer'
    const full = 'startup customer price'
    expect(found('startup customer price', [some, full])).toEqual([full, `${some} ~`])
    expect(found('startup customer price', [some, full, full, full])).toEqual([full, full, full])
  })

  it('takes half of the words only when asked, and when nothing holds them all', () => {
    expect(found('bakery customers', ['a customer', 'an oven'])).toEqual([])
    expect(found('bakery customers', ['a customer', 'an oven'], true)).toEqual(['a customer ~'])
    expect(found('bakery customers', ['a customer', 'bakery customer'], true)).toEqual([
      'bakery customer',
    ])
  })

  it('takes nothing without a topic', () => {
    expect(found('', ['a customer'])).toEqual([])
  })
})
