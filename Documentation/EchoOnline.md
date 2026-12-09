# Echo Online

Accounts, friends, activity, an inbox, shared playlists, live rooms, the leaderboard,
stats and daily discovery. iOS, Android and Windows talk to the same Supabase project
over its REST API.

## Set up the project

1. In Supabase, open **SQL Editor → New query**, paste `Documentation/EchoOnline.sql` and press **Run**.
   You can run it again after an update: it only adds what is missing.
2. Under **Authentication → Sign In / Providers → Email**, turn off **Confirm email** if accounts
   should work at once (otherwise people confirm through the e-mail first).
3. Under **Authentication → URL Configuration → Redirect URLs**, add `echo://auth-callback`.
   Google and Apple send people back to Echo through this address.

The app has the project URL and the publishable key built in (`EchoOnlineConfig`). Never put the
`service_role`/secret key in the app.

## Sign-in methods

| Method | What Supabase needs |
| --- | --- |
| E-mail and password | Nothing extra. |
| Phone number (SMS code) | **Providers → Phone** on, with an SMS provider (Twilio, MessageBird, Vonage or Textlocal). The provider charges per text. |
| Google | **Providers → Google** on, with a Client ID and Client Secret from Google Cloud Console (OAuth client of type *Web application*). In Google, add `https://<project>.supabase.co/auth/v1/callback` as an authorized redirect URI. |
| Apple | **Providers → Apple** on, with a Services ID, Team ID, Key ID and private key from an Apple Developer account (paid). Add the same Supabase callback URL as return URL in the Services ID. |

Google and Apple open in a secure browser window and return to Echo through `echo://auth-callback`.
Accounts made with a phone, Google or Apple start with a generated username (`user` + letters and
digits); Echo asks for a real one after the first sign-in.

## Inbox notifications

Songs, albums, artists and playlists sent by friends land in the inbox. Echo shows an iOS
notification for each new item:

- while Echo runs, also in the background while music plays (checked every 30 seconds);
- otherwise when iOS wakes Echo for Background App Refresh (the same check the podcast
  notifications use, about every 15 minutes or less often, as iOS decides).

These are local notifications: no push server or Apple push certificate is needed, so they work
with SideStore too. Background App Refresh must be on for Echo in the iOS settings.
