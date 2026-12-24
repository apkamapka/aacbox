import type { Database } from './database.ts'
import type { Push, PushResult } from './firebase.ts'

export interface Sender {
  send(push: Push): Promise<PushResult>
}

export interface Services {
  database: Database
  firebase: Sender | null
}

interface Phone {
  token: string
  lang: string
}

type Body = Record<string, unknown>
type Reply = Record<string, unknown>

/** Błąd do odesłania: kod HTTP i krótka nazwa dla programu. */
class Refusal extends Error {
  constructor(readonly status: number, readonly code: string) {
    super(code)
  }
}

const HEX16 = /^[0-9a-f]{16}$/
const HEX32 = /^[0-9a-f]{32}$/
const MAX_BODY = 8192

/**
 * POST z JSON-em `{op, box, key, …}`. Odpowiedź: `{ok: true, …}` albo `{ok: false, err: "<kod>"}`.
 *
 * Pudełko: ping, call, state, end. Telefon: register, unregister, drop, calls, ack.
 */
export function createHandler({ database, firebase }: Services): (request: Request) => Promise<Response> {
  /** Wywołanie bazy; `err` z bazy zamienia na odpowiedź z błędem. */
  async function db(name: string, args: Record<string, unknown>): Promise<Record<string, unknown>> {
    const result = await database(name, args)
    const err = result.err
    if (typeof err === 'string') throw new Refusal(err === 'auth' ? 403 : err === 'busy' ? 429 : 404, err)
    return result
  }

  /** Wysyła na wszystkie telefony; tokeny, których Firebase już nie zna, usuwa. */
  async function sendAll(phones: Phone[], compose: (phone: Phone) => Omit<Push, 'token'>): Promise<number> {
    if (!firebase) return 0
    const results = await Promise.all(phones.map(async (phone) => {
      try {
        const result = await firebase.send({ token: phone.token, ...compose(phone) })
        if (result === 'gone') await database('forget_token', { p_token: phone.token })
        return result
      } catch (error) {
        console.error('powiadomienie:', error)
        return 'error'
      }
    }))
    return results.filter((result) => result === 'ok').length
  }

  async function run(body: Body): Promise<Reply> {
    const box = match(body.box, HEX16)
    const auth = { p_box: box, p_key_hash: await sha256(match(body.key, HEX32)) }

    switch (body.op) {
      case 'ping':
        // Pudełko sprawdza serwer zaraz po połączeniu z Wi-Fi; może być jeszcze nieznane.
        return { fcm: firebase !== null }

      case 'call': {
        const call = match(body.call, HEX16)
        const card = text(body.card, 24)
        const label = text(body.label, 80)
        const name = text(body.name, 40)
        const test = body.test === 1
        const result = await db('call', {
          ...auth,
          p_call: call,
          p_card: card,
          p_label: label,
          p_name: name,
          p_n: count(body.n, 1),
          p_acks: count(body.acks, 0),
          p_test: test,
        })
        const reply = { acks: result.acks, by: result.by, fcm: firebase !== null }
        if (!result.push) return { ...reply, sent: 0 }
        const phones = result.phones as Phone[]
        const minutes = Number(result.minutes ?? 0)
        const data = { type: 'call', box, call, card, label, name, test: test ? '1' : '0' }
        const sent = await sendAll(phones, ({ lang }) => ({
          title: test ? words(lang).test : label || words(lang).card(card),
          body: test ? words(lang).testBody(name) : minutes > 0 ? words(lang).waiting(name, minutes) : name,
          group: call,
          quiet: false,
          data,
        }))
        return { ...reply, sent }
      }

      case 'state':
        return pick(await db('state', { ...auth, p_call: match(body.call, HEX16) }), ['acks', 'by'])

      case 'end':
        await db('end', { ...auth, p_call: match(body.call, HEX16) })
        return {}

      case 'register': {
        const token = text(body.token, 4096)
        if (token.length < 10) throw new Refusal(400, 'args')
        const result = await db('register', {
          ...auth,
          p_phone: match(body.phone, HEX16),
          p_token: token,
          p_lang: body.lang === 'en' ? 'en' : 'pl',
          p_name: text(body.name, 40),
        })
        return { phones: result.phones, fcm: firebase !== null }
      }

      case 'unregister':
        await db('unregister', { ...auth, p_phone: match(body.phone, HEX16) })
        return {}

      case 'drop':
        await db('drop', auth)
        return {}

      case 'calls': {
        const call = body.call === undefined ? null : match(body.call, HEX16)
        return pick(await db('calls_for_phone', { ...auth, p_call: call }), ['calls'])
      }

      case 'ack': {
        const call = match(body.call, HEX16)
        const result = await db('ack', { ...auth, p_phone: match(body.phone, HEX16), p_call: call })
        const by = String(result.by ?? '')
        if (result.first) {
          const label = String(result.label ?? '')
          const card = String(result.card ?? '')
          await sendAll(result.phones as Phone[], ({ lang }) => ({
            title: result.test ? words(lang).test : label || words(lang).card(card),
            body: words(lang).coming(by),
            group: call,
            quiet: true,
            data: { type: 'ack', box, call, by },
          }))
        }
        return { first: result.first, by, ended: result.ended }
      }

      default:
        throw new Refusal(400, 'op')
    }
  }

  return async (request) => {
    if (request.method !== 'POST') return json(405, { ok: false, err: 'method' })
    try {
      const raw = await request.text()
      if (raw.length > MAX_BODY) throw new Refusal(413, 'size')
      let body: unknown
      try {
        body = JSON.parse(raw)
      } catch {
        throw new Refusal(400, 'json')
      }
      if (typeof body !== 'object' || body === null || Array.isArray(body)) throw new Refusal(400, 'json')
      return json(200, { ok: true, ...(await run(body as Body)) })
    } catch (error) {
      if (error instanceof Refusal) return json(error.status, { ok: false, err: error.code })
      console.error(error)
      return json(500, { ok: false, err: 'server' })
    }
  }
}

function json(status: number, body: Reply): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })
}

function match(value: unknown, pattern: RegExp): string {
  if (typeof value !== 'string' || !pattern.test(value)) throw new Refusal(400, 'args')
  return value
}

/** Tekst w jednym wierszu, przycięty do `max` znaków (całych, nie połówek emoji). */
function text(value: unknown, max: number): string {
  if (typeof value !== 'string') return ''
  // deno-lint-ignore no-control-regex
  return [...value.replace(/[\u0000-\u001f]+/g, ' ').trim()].slice(0, max).join('')
}

function count(value: unknown, min: number): number {
  const n = Number(value)
  return Number.isInteger(n) && n >= min && n < 1_000_000 ? n : min
}

function pick(from: Record<string, unknown>, names: string[]): Reply {
  return Object.fromEntries(names.map((name) => [name, from[name]]))
}

async function sha256(value: string): Promise<string> {
  const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value))
  return [...new Uint8Array(hash)].map((byte) => byte.toString(16).padStart(2, '0')).join('')
}

const polish = {
  card: (id: string) => `Karta ${id}`,
  waiting: (name: string, minutes: number) => `${name} · karta leży od ${minutes} min`,
  coming: (who: string) => (who ? `${who} idzie` : 'Ktoś już idzie'),
  test: 'Próba powiadomień',
  testBody: (name: string) => `${name}: powiadomienia działają`,
}

const english: typeof polish = {
  card: (id: string) => `Card ${id}`,
  waiting: (name: string, minutes: number) => `${name} · the card has been there for ${minutes} min`,
  coming: (who: string) => (who ? `${who} is on the way` : 'Someone is on the way'),
  test: 'Notification test',
  testBody: (name: string) => `${name}: notifications work`,
}

function words(lang: string): typeof polish {
  return lang === 'en' ? english : polish
}
