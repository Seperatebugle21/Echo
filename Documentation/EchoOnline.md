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

## Playlists on all devices

Echo Online → **Playlists on all devices** (off by default, per account) puts every playlist on the
device, with its songs, in the `account_playlists` table. It works the same on iPhone, iPad, Windows and
Android (`Windows/src/store/accountPlaylists.ts`, shared by the Android app), so a playlist made on the
PC shows up on the phone and the other way round. Run the updated `EchoOnline.sql`
once to add it. Every device of the account where the switch is on then shows the same playlists:

- Songs the device has play as usual; songs it lacks are listed under **Not on this device**, each with
  a download button, plus **Download all**. A downloaded song takes its place in the playlist.
- Each device syncs when it is online (every two minutes, and soon after a playlist changes). Changes
  are merged against what both sides had at the last sync, so a song added on one device and one
  removed on another both stick. Renames carry over.
- A playlist that is already on the account with the same name and the same songs is linked, never
  uploaded twice. The same name with other songs asks what to do: **Merge** (all songs of both, none
  twice), **Keep both**, or **Don’t sync this playlist**. Until then, and for a playlist kept on the
  device only, the playlist shows *This playlist is not online* with the reason and **Try again**,
  which brings the choices back.
- Deleting a synced playlist deletes it on the other devices (the row stays as `deleted`). Smart
  playlists and playlists shared with friends are not part of it. Turning the switch off or signing
  out keeps the playlists on the device as ordinary playlists.

## Inbox notifications

Songs, albums, artists and playlists sent by friends land in the inbox. Echo shows an iOS
notification for each new item:

- while Echo runs, also in the background while music plays (checked every 30 seconds);
- otherwise when iOS wakes Echo for Background App Refresh (the same check the podcast
  notifications use, about every 15 minutes or less often, as iOS decides).

These are local notifications: no push server or Apple push certificate is needed, so they work
with SideStore too. Background App Refresh must be on for Echo in the iOS settings.
