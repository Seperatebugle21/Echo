import { extra } from '../../Windows/src/i18n/extra';

// The Windows app's own texts, reworded where they describe Windows.

const android: Record<string, Record<string, string>> = {
  en: {
    win_downloads_background: 'Downloads keep going while Echo is in the background. You get a notification when everything is done.',
    win_made_with: 'Echo for Android · built with Capacitor and React',
    win_ytdlp_detail: 'Echo includes yt-dlp and FFmpeg for Android. yt-dlp can be updated here without a new version of Echo.',
    win_diagnostics_detail: 'The log helps when a download or import does not work.',
    win_music_folder_detail: 'Downloads and imported songs are saved in Echo\'s own folder on this phone (Android/data). Back up your library with Back up & restore.',
    win_drop_hint: 'Tip: import songs or a whole folder from your phone with the buttons above.',
    win_parallel_downloads: 'Simultaneous downloads',
  },
  nl: {
    win_downloads_background: 'Downloads gaan door terwijl Echo op de achtergrond staat. Je krijgt een melding wanneer alles klaar is.',
    win_made_with: 'Echo voor Android · gemaakt met Capacitor en React',
    win_ytdlp_detail: 'Echo bevat yt-dlp en FFmpeg voor Android. yt-dlp kan hier bijgewerkt worden zonder nieuwe versie van Echo.',
    win_diagnostics_detail: 'Het logboek helpt wanneer een download of import niet lukt.',
    win_music_folder_detail: 'Downloads en geïmporteerde nummers worden bewaard in de eigen map van Echo op deze telefoon (Android/data). Maak een reservekopie van je bibliotheek met Reservekopie en herstel.',
    win_drop_hint: 'Tip: importeer nummers of een hele map van je telefoon met de knoppen hierboven.',
  },
};

export function applyAndroidTexts(): void {
  for (const [lang, texts] of Object.entries(android)) extra[lang] = { ...(extra[lang] ?? {}), ...texts };
}
