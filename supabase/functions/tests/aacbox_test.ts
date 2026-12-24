// Cały serwer na prawdziwym Postgresie (PGlite) i z udawanym Firebase:
//   deno test --allow-all supabase/functions/tests
import { PGlite } from 'npm:@electric-sql/pglite@0.3'
import { deepStrictEqual as assertEquals, ok as assert } from 'node:assert/strict'
import { createHandler } from '../aacbox/handler.ts'
import { database } from '../aacbox/database.ts'
import { Firebase } from '../aacbox/firebase.ts'

const BOX = '0123456789abcdef'
const KEY = '00112233445566778899aabbccddeeff'
const MUM = 'aaaaaaaaaaaaaaaa'
const DAD = 'bbbbbbbbbbbbbbbb'
const CALL = '1111111111111111'

const migration = await Deno.readTextFile(new URL('../../migrations/20261224150000_aacbox.sql', import.meta.url))

interface Sent {
  token: string
  notification: { title: string; body: string }
  data: Record<string, string>
  android: { priority: string; collapse_key: string; notification: Record<string, string> }
  apns: { headers: Record<string, string>; payload: { aps: Record<string, string> } }
}

/** Baza z rolami jak w Supabase, PostgREST i Firebase na lokalnych portach. */
async function start() {
  const db = await PGlite.create()
  await db.exec(`
    create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
    grant usage on schema public to anon, authenticated, service_role;
    alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
    alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
  `)
  await db.exec(migration)

  const rest = Deno.serve({ port: 0, onListen() {} }, async (request) => {
    const name = new URL(request.url).pathname.replace('/rest/v1/rpc/', '')
    assertEquals(request.headers.get('apikey'), 'sb_secret_test')
    assertEquals(request.headers.get('authorization'), null)
    const args = await request.json() as Record<string, unknown>
    const names = Object.keys(args)
    try {
      await db.exec('set role service_role')
      const result = await db.query<{ r: unknown }>(
        `select public.${name}(${names.map((n, i) => `${n} => $${i + 1}`).join(', ')}) as r`,
        Object.values(args),
      )
      return Response.json(result.rows[0].r === '' ? null : result.rows[0].r)
    } catch (error) {
      return Response.json({ message: String(error) }, { status: 400 })
    } finally {
      await db.exec('reset role')
    }
  })

  const keys = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  )
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey('pkcs8', keys.privateKey))
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...pkcs8)).replace(/.{64}/g, '$&\n')}\n-----END PRIVATE KEY-----\n`

  const sent: Sent[] = []
  const gone = new Set<string>()
  let logins = 0
  const google = Deno.serve({ port: 0, onListen() {} }, async (request) => {
    const url = new URL(request.url)
    if (url.pathname === '/token') {
      logins++
      const [head, body, signature] = ((await request.formData()).get('assertion') as string).split('.')
      const bytes = Uint8Array.from(atob(signature.replaceAll('-', '+').replaceAll('_', '/')), (c) => c.charCodeAt(0))
      assert(await crypto.subtle.verify('RSASSA-PKCS1-v1_5', keys.publicKey, bytes, new TextEncoder().encode(`${head}.${body}`)))
      return Response.json({ access_token: 'ya29.test', expires_in: 3599 })
    }
    assertEquals(url.pathname, '/v1/projects/aacbox-test/messages:send')
    assertEquals(request.headers.get('authorization'), 'Bearer ya29.test')
    const { message } = await request.json()
    if (gone.has(message.token)) {
      return Response.json({ error: { status: 'NOT_FOUND', details: [{ errorCode: 'UNREGISTERED' }] } }, { status: 404 })
    }
    sent.push(message)
    return Response.json({ name: 'projects/aacbox-test/messages/1' })
  })

  Deno.env.set('SUPABASE_URL', `http://127.0.0.1:${rest.addr.port}`)
  Deno.env.set('SUPABASE_SECRET_KEYS', JSON.stringify({ default: 'sb_secret_test' }))
  const firebase = new Firebase({
    project_id: 'aacbox-test',
    client_email: 'test@aacbox-test.iam.gserviceaccount.com',
    private_key: pem,
    token_uri: `http://127.0.0.1:${google.addr.port}/token`,
  }, `http://127.0.0.1:${google.addr.port}`)
  const handler = createHandler({ database: database(), firebase })

  async function ask(body: Record<string, unknown>, handle = handler) {
    const response = await handle(new Request('http://x/', { method: 'POST', body: JSON.stringify({ box: BOX, key: KEY, ...body }) }))
    // deno-lint-ignore no-explicit-any
    return { status: response.status, ...(await response.json()) } as any
  }

  return {
    db,
    ask,
    sent,
    gone,
    logins: () => logins,
    register: (phone: string, token: string, name: string, lang = 'pl') => ask({ op: 'register', phone, token, name, lang }),
    call: (n: number, acks = 0, extra = {}) =>
      ask({ op: 'call', call: CALL, card: '7', label: 'Pić', name: 'Pudełko Zosi', n, acks, ...extra }),
    async stop() {
      await rest.shutdown()
      await google.shutdown()
      await db.close()
    },
  }
}

function test(name: string, run: (s: Awaited<ReturnType<typeof start>>) => Promise<void>) {
  Deno.test({
    name,
    sanitizeResources: false,
    sanitizeOps: false,
    async fn() {
      const server = await start()
      try {
        await run(server)
      } finally {
        await server.stop()
      }
    },
  })
}

test('karta → powiadomienie → „Idę” → przypomnienie → koniec', async (s) => {
  assertEquals(await s.register(MUM, 'token-mamy-1', 'Mama'), { status: 200, ok: true, phones: 1, fcm: true })
  assertEquals((await s.register(DAD, 'token-taty-1', 'Dad', 'en')).phones, 2)

  assertEquals(await s.call(1), { status: 200, ok: true, acks: 0, by: '', fcm: true, sent: 2 })
  assertEquals(s.sent.length, 2)
  const push = s.sent.find((m) => m.token === 'token-mamy-1')!
  assertEquals(push.notification, { title: 'Pić', body: 'Pudełko Zosi' })
  assertEquals(push.data, {
    type: 'call', box: BOX, call: CALL, card: '7', label: 'Pić', name: 'Pudełko Zosi', test: '0',
  })
  assertEquals(push.android.priority, 'HIGH')
  assertEquals(push.android.notification.channel_id, 'calls')
  assertEquals(push.android.notification.tag, CALL)
  assertEquals(push.apns.headers['apns-collapse-id'], CALL)
  assertEquals(push.apns.payload.aps.sound, 'default')

  // Powtórzona prośba (pudełko nie dostało odpowiedzi) nie budzi telefonów drugi raz.
  assertEquals((await s.call(1)).sent, 0)
  assertEquals(s.sent.length, 2)

  assertEquals((await s.ask({ op: 'state', call: CALL })).acks, 0)
  let list = (await s.ask({ op: 'calls' })).calls
  assertEquals(list.length, 1)
  assertEquals([list[0].label, list[0].acked, list[0].ended], ['Pić', false, false])

  // Mama klika „Idę”: pudełko się dowiaduje, tata dostaje cichą wiadomość po angielsku.
  s.sent.length = 0
  assertEquals(await s.ask({ op: 'ack', phone: MUM, call: CALL }), { status: 200, ok: true, first: true, by: 'Mama', ended: false })
  assertEquals(s.sent.map((m) => [m.token, m.notification.body]), [['token-taty-1', 'Mama is on the way']])
  assertEquals(s.sent[0].android.notification.channel_id, 'info')
  assertEquals(s.sent[0].android.notification.sound, undefined)
  assertEquals(s.sent[0].apns.payload.aps['interruption-level'], 'passive')
  // Drugie kliknięcie nic nie zmienia.
  assertEquals((await s.ask({ op: 'ack', phone: DAD, call: CALL })).first, false)
  const state = await s.ask({ op: 'state', call: CALL })
  assertEquals([state.acks, state.by], [1, 'Mama'])

  // Pudełko nie wiedziało jeszcze o „Idę” (acks: 0): przypomnienie nie wychodzi.
  s.sent.length = 0
  const late = await s.call(2, 0)
  assertEquals([late.sent, late.acks, late.by], [0, 1, 'Mama'])
  // Po przerwie karta dalej leży: przypomnienie wychodzi z liczbą minut i „Idę” trzeba kliknąć znowu.
  await s.db.exec(`update public.aacbox_calls set started_at = now() - interval '6 minutes'`)
  assertEquals((await s.call(2, 1)).sent, 2)
  assertEquals(s.sent.find((m) => m.token === 'token-mamy-1')!.notification.body, 'Pudełko Zosi · karta leży od 6 min')
  assertEquals(s.sent.find((m) => m.token === 'token-taty-1')!.notification.body, 'Pudełko Zosi · the card has been there for 6 min')
  list = (await s.ask({ op: 'calls' })).calls
  assertEquals([list[0].acked, list[0].by, list[0].seconds >= 360], [false, '', true])
  assertEquals((await s.ask({ op: 'ack', phone: DAD, call: CALL })).by, 'Dad')
  assertEquals((await s.ask({ op: 'state', call: CALL })).acks, 2)

  // Karta zdjęta.
  assertEquals((await s.ask({ op: 'end', call: CALL })).ok, true)
  assertEquals((await s.ask({ op: 'calls' })).calls, [])
  assertEquals((await s.ask({ op: 'calls', call: CALL })).calls[0].ended, true)
  assertEquals((await s.ask({ op: 'ack', phone: MUM, call: CALL })).ended, true)
  assertEquals(s.logins(), 1) // token Google używany wielokrotnie
})

test('obcy klucz, nieznane pudełko, złe dane', async (s) => {
  assertEquals([(await s.call(1)).status, (await s.call(1)).err], [404, 'nobox'])
  assertEquals(await s.ask({ op: 'ping' }), { status: 200, ok: true, fcm: true })
  await s.register(MUM, 'token-mamy-1', 'Mama')
  const wrong = { key: 'ffffffffffffffffffffffffffffffff' }
  for (const op of ['register', 'call', 'state', 'end', 'ack', 'calls', 'unregister', 'drop']) {
    const reply = await s.ask({ op, phone: DAD, token: 'token-obcego', call: CALL, n: 1, ...wrong })
    assertEquals([op, reply.status, reply.err], [op, 403, 'auth'])
  }
  assertEquals((await s.ask({ op: 'call', call: "' or 1=1", n: 1 })).status, 400)
  assertEquals((await s.ask({ op: 'ping', box: 'x' })).status, 400)
  assertEquals((await s.ask({ op: 'coś' })).err, 'op')
  assertEquals((await s.ask({ op: 'ack', phone: MUM, call: '2222222222222222' })).err, 'nocall')
  const handler = createHandler({ database: database(), firebase: null })
  assertEquals((await handler(new Request('http://x/', { method: 'POST', body: '[]' }))).status, 400)
  assertEquals((await handler(new Request('http://x/', { method: 'POST', body: '{' }))).status, 400)
  assertEquals((await handler(new Request('http://x/', { method: 'POST', body: 'a'.repeat(9000) }))).status, 413)
  assertEquals((await handler(new Request('http://x/'))).status, 405)
  // Bez sekretu Firebase karta i tak się zapisuje, a aplikacja wie, czego brakuje.
  assertEquals(await s.ask({ op: 'call', call: CALL, card: '7', label: 'Pić', name: '', n: 1, acks: 0 }, handler), {
    status: 200, ok: true, acks: 0, by: '', fcm: false, sent: 0,
  })
})

test('telefony: zmiana tokenu, odinstalowana aplikacja, limit, wyłączenie', async (s) => {
  await s.register(MUM, 'token-mamy-1', 'Mama')
  assertEquals((await s.register(MUM, 'token-mamy-2', 'Mama')).phones, 1)
  // Ta sama aplikacja po wyczyszczeniu danych: nowy identyfikator, ten sam token.
  assertEquals((await s.register(DAD, 'token-mamy-2', 'Mama')).phones, 1)
  await s.register(MUM, 'token-taty-1', 'Tata')
  s.gone.add('token-taty-1')
  assertEquals((await s.call(1)).sent, 1)
  assertEquals((await s.register(DAD, 'token-mamy-2', 'Mama')).phones, 1) // martwy telefon zniknął

  for (let i = 0; i < 14; i++) {
    await s.db.exec(`update public.aacbox_phones set updated_at = updated_at - interval '1 minute'`)
    await s.register(i.toString(16).padStart(16, '0'), `token-numer-${i}`, `Telefon ${i}`)
  }
  const rows = await s.db.query<{ name: string }>('select name from public.aacbox_phones order by updated_at desc')
  assertEquals(rows.rows.length, 10)
  assertEquals(rows.rows[0].name, 'Telefon 13')

  assertEquals((await s.ask({ op: 'unregister', phone: (13).toString(16).padStart(16, '0') })).ok, true)
  assertEquals((await s.db.query('select 1 from public.aacbox_phones')).rows.length, 9)
  assertEquals((await s.ask({ op: 'drop' })).ok, true)
  assertEquals((await s.call(2)).err, 'nobox')
  for (const table of ['boxes', 'phones', 'calls']) {
    assertEquals((await s.db.query(`select 1 from public.aacbox_${table}`)).rows.length, 0)
  }
})

test('próba powiadomień i długie teksty', async (s) => {
  await s.register(MUM, 'token-mamy-1', 'M'.repeat(100))
  assertEquals((await s.call(1, 0, { test: 1, label: '', card: '' })).sent, 1)
  assertEquals(s.sent[0].notification, { title: 'Próba powiadomień', body: 'Pudełko Zosi: powiadomienia działają' })
  assertEquals((await s.ask({ op: 'calls' })).calls, []) // próba nie pokazuje się jako wezwanie
  assertEquals((await s.ask({ op: 'calls', call: CALL })).calls[0].test, true)
  s.sent.length = 0
  const label = '🥤'.repeat(100) + '\u0000\n'
  assertEquals((await s.ask({ op: 'call', call: '3333333333333333', card: 'U04A1B2C3D4E5F6', label, name: 'x', n: 1, acks: 0 })).sent, 1)
  assertEquals([...s.sent[0].notification.title].length, 80)
  await s.ask({ op: 'call', call: '4444444444444444', card: '12', label: '', name: 'x', n: 1, acks: 0 })
  assertEquals(s.sent[1].notification.title, 'Karta 12')
})

test('publiczny klucz nie ma dostępu do niczego', async (s) => {
  await s.register(MUM, 'token-mamy-1', 'Mama')
  for (const role of ['anon', 'authenticated']) {
    for (const sql of [
      'select * from public.aacbox_phones',
      'select * from public.aacbox_boxes',
      'delete from public.aacbox_calls',
      `select public.aacbox_state('${BOX}', 'x', '${CALL}')`,
      `select public.aacbox_forget_token('token-mamy-1')`,
    ]) {
      let refused = ''
      try {
        await s.db.exec(`set role ${role}`)
        await s.db.exec(sql)
      } catch (error) {
        refused = String(error)
      } finally {
        await s.db.exec('reset role')
      }
      assert(refused.includes('permission denied'), `${role}: ${sql}: ${refused || 'dozwolone!'}`)
    }
  }
})
