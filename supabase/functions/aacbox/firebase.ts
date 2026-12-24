/** Jedno powiadomienie na jeden telefon. */
export interface Push {
  token: string
  title: string
  body: string
  /** Powiadomienia o tej samej grupie zastępują się na telefonie. */
  group: string
  /** true = bez dźwięku (np. „Mama idzie”). */
  quiet: boolean
  data: Record<string, string>
}

export type PushResult = 'ok' | 'gone' | 'error'

interface ServiceAccount {
  project_id: string
  client_email: string
  private_key: string
  token_uri?: string
}

const TTL_SECONDS = 600 // po 10 minutach wezwanie jest nieaktualne

/** Wysyłanie przez Firebase Cloud Messaging (HTTP v1). */
export class Firebase {
  private accessToken: Promise<string> | null = null
  private accessTokenUntil = 0

  constructor(private readonly account: ServiceAccount, private readonly fcm = 'https://fcm.googleapis.com') {}

  /** null = brak sekretu albo to nie jest klucz konta usługi. */
  static fromSecret(secret: string | undefined): Firebase | null {
    if (!secret) return null
    try {
      const account = JSON.parse(secret) as ServiceAccount
      if (account.project_id && account.client_email && account.private_key) return new Firebase(account)
    } catch {
      // niżej
    }
    console.error('AACBOX_FIREBASE nie wygląda na klucz konta usługi Firebase')
    return null
  }

  async send(push: Push): Promise<PushResult> {
    const response = await fetch(`${this.fcm}/v1/projects/${this.account.project_id}/messages:send`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${await this.token()}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ message: message(push) }),
      signal: AbortSignal.timeout(8000),
    })
    if (response.ok) {
      await response.body?.cancel()
      return 'ok'
    }
    const text = await response.text()
    // Aplikacja odinstalowana albo token wymieniony na nowy.
    if (response.status === 404 || text.includes('UNREGISTERED')) return 'gone'
    if (response.status === 401) this.accessToken = null
    console.error(`FCM ${response.status}: ${text.slice(0, 400)}`)
    return 'error'
  }

  /** Token dostępu Google, ważny godzinę. Kilka telefonów naraz czeka na jeden wspólny. */
  private token(): Promise<string> {
    if (!this.accessToken || Date.now() > this.accessTokenUntil) {
      this.accessTokenUntil = Date.now() + 55 * 60_000
      this.accessToken = this.login()
      this.accessToken.catch(() => (this.accessToken = null))
    }
    return this.accessToken
  }

  /** Logowanie kontem usługi: JWT podpisany jego kluczem wymieniamy na token. */
  private async login(): Promise<string> {
    const now = Math.floor(Date.now() / 1000)
    const audience = this.account.token_uri ?? 'https://oauth2.googleapis.com/token'
    const unsigned = `${base64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }))}.${base64url(JSON.stringify({
      iss: this.account.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: audience,
      iat: now,
      exp: now + 3600,
    }))}`
    const key = await crypto.subtle.importKey(
      'pkcs8',
      pemBytes(this.account.private_key),
      { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
      false,
      ['sign'],
    )
    const signature = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(unsigned))
    const response = await fetch(audience, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
        assertion: `${unsigned}.${base64url(new Uint8Array(signature))}`,
      }),
      signal: AbortSignal.timeout(8000),
    })
    if (!response.ok) throw new Error(`Google OAuth ${response.status}: ${(await response.text()).slice(0, 300)}`)
    return (await response.json()).access_token
  }
}

function message(push: Push): Record<string, unknown> {
  return {
    token: push.token,
    notification: { title: push.title, body: push.body },
    data: push.data,
    android: {
      priority: push.quiet ? 'NORMAL' : 'HIGH',
      ttl: `${TTL_SECONDS}s`,
      collapse_key: push.group,
      notification: {
        channel_id: push.quiet ? 'info' : 'calls', // kanały zakłada aplikacja (lib/cloud/push_service.dart)
        tag: push.group,
        ...(push.quiet ? {} : { sound: 'default', notification_priority: 'PRIORITY_MAX' }),
      },
    },
    apns: {
      headers: {
        'apns-priority': push.quiet ? '5' : '10',
        'apns-collapse-id': push.group,
        'apns-expiration': `${Math.floor(Date.now() / 1000) + TTL_SECONDS}`,
      },
      payload: {
        aps: {
          'thread-id': push.data.box ?? 'aacbox',
          'interruption-level': push.quiet ? 'passive' : 'active',
          ...(push.quiet ? {} : { sound: 'default' }),
        },
      },
    },
  }
}

function base64url(data: string | Uint8Array): string {
  const bytes = typeof data === 'string' ? new TextEncoder().encode(data) : data
  let binary = ''
  for (const byte of bytes) binary += String.fromCharCode(byte)
  return btoa(binary).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '')
}

function pemBytes(pem: string): Uint8Array<ArrayBuffer> {
  const base64 = pem.replaceAll('\\n', '\n').replace(/-----[A-Z ]+-----/g, '').replace(/\s+/g, '')
  return Uint8Array.from(atob(base64), (c) => c.charCodeAt(0))
}
