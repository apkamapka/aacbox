// Serwer powiadomień aacbox (Supabase Edge Function).
//
// Pudełko zgłasza, że leży na nim karta, a serwer wysyła powiadomienia na telefony
// opiekunów (Firebase Cloud Messaging: Android i iPhone). Telefon odsyła „Idę”,
// pudełko odbiera to przy następnym pytaniu. Opis: docs/protocol.md
//
// Potrzebny sekret AACBOX_FIREBASE: cały plik JSON klucza konta usługi z Firebase
// (Ustawienia projektu → Konta usługi → Wygeneruj nowy klucz prywatny).
import { Firebase } from './firebase.ts'
import { database } from './database.ts'
import { createHandler } from './handler.ts'

Deno.serve(createHandler({ database: database(), firebase: Firebase.fromSecret(Deno.env.get('AACBOX_FIREBASE')) }))
