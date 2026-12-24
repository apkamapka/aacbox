/** Wywołuje funkcję bazy `aacbox_<name>` (migrations/…_aacbox.sql). */
export type Database = (name: string, args: Record<string, unknown>) => Promise<Record<string, unknown>>

/** Klucz serwera: nowy (sb_secret_…) albo starszy service_role. */
function secretKey(): string {
  const keys = Deno.env.get('SUPABASE_SECRET_KEYS')
  if (keys) {
    try {
      const parsed = JSON.parse(keys)
      const key = parsed.default ?? Object.values(parsed)[0]
      if (typeof key === 'string' && key) return key
    } catch {
      // zły format: próbujemy starszego klucza
    }
  }
  return Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
}

export function database(): Database {
  const url = Deno.env.get('SUPABASE_URL') ?? ''
  const key = secretKey()
  const headers: Record<string, string> = { 'Content-Type': 'application/json', apikey: key }
  // Nowe klucze nie są tokenami JWT i nie mogą iść w nagłówku Authorization.
  if (!key.startsWith('sb_')) headers.Authorization = `Bearer ${key}`

  return async (name, args) => {
    const response = await fetch(`${url}/rest/v1/rpc/aacbox_${name}`, {
      method: 'POST',
      headers,
      body: JSON.stringify(args),
      signal: AbortSignal.timeout(8000),
    })
    const text = await response.text()
    if (!response.ok) throw new Error(`baza: ${name} ${response.status} ${text.slice(0, 300)}`)
    return text ? (JSON.parse(text) ?? {}) : {}
  }
}
