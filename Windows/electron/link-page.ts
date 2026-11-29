// The Echo Link page for phone browsers (Android or iPhone without the app):
// pair with the code, control the PC, browse the library, download songs to
// the phone and send songs from the phone to the PC.

const escape = (s: string) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

export function remotePage(name: string): string {
  return `<!doctype html>
<html lang="en"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#111214"><meta name="apple-mobile-web-app-capable" content="yes">
<title>Echo · ${escape(name)}</title>
<style>
:root{--accent:#ff3b30;--bg:#111214;--card:#1c1d21;--fill:rgba(255,255,255,.08);--text:#fff;--text2:rgba(235,235,245,.6);color-scheme:dark}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
body{margin:0;font:15px -apple-system,BlinkMacSystemFont,'Segoe UI',Inter,sans-serif;background:var(--bg);color:var(--text);padding:env(safe-area-inset-top) 0 calc(env(safe-area-inset-bottom) + 20px)}
header{padding:22px 18px 6px}h1{margin:0;font-size:30px;font-weight:800;letter-spacing:-.02em}.sub{color:var(--text2);font-size:13px;margin-top:2px}
.card{background:var(--card);border-radius:22px;margin:12px 14px;padding:16px}
.np{display:flex;gap:14px;align-items:center}.np img{width:76px;height:76px;border-radius:12px;object-fit:cover;background:var(--fill)}
.np .t{font-weight:700;font-size:17px}.np .a{color:var(--text2);font-size:14px}.trunc{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.ctrl{display:flex;justify-content:space-around;align-items:center;margin-top:16px}
button{font:inherit;color:inherit;background:none;border:0;padding:0}
.b{width:52px;height:52px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:var(--fill)}
.b.big{width:66px;height:66px;background:#fff;color:#000}.b.on{color:var(--accent)}
svg{width:24px;height:24px;fill:currentColor}
input[type=range]{width:100%;accent-color:#fff}
.times{display:flex;justify-content:space-between;color:var(--text2);font-size:12px;margin-top:4px}
.field{width:100%;height:42px;border-radius:12px;border:0;background:var(--fill);color:var(--text);padding:0 14px;font:inherit}
.tabs{display:flex;gap:8px;margin:14px 14px 0}.tab{flex:1;height:38px;border-radius:19px;background:var(--fill);font-weight:600;font-size:14px}.tab.on{background:#fff;color:#000}
.row{display:flex;align-items:center;gap:12px;padding:8px 0;border-bottom:.5px solid rgba(255,255,255,.08)}.row:last-child{border:0}
.row img{width:46px;height:46px;border-radius:8px;object-fit:cover;background:var(--fill);flex-shrink:0}.row .m{flex:1;min-width:0}.row .a{color:var(--text2);font-size:13px}
.icon{width:38px;height:38px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:var(--fill);flex-shrink:0;color:#fff;text-decoration:none}
.btn{height:46px;border-radius:23px;background:var(--accent);color:#fff;font-weight:700;width:100%;margin-top:10px}
.code{letter-spacing:10px;text-align:center;font-size:26px;font-weight:700;height:56px}
.msg{color:var(--text2);font-size:13px;margin-top:8px;line-height:1.4}.hidden{display:none!important}
.bar{height:6px;border-radius:3px;background:var(--fill);overflow:hidden;margin-top:8px}.bar div{height:100%;background:var(--accent);width:0}
</style></head><body>
<header><h1>Echo</h1><div class="sub">${escape(name)} · Echo Link</div></header>
<section id="pair" class="card hidden">
  <div style="font-weight:700;font-size:18px">Connect to your PC</div>
  <div class="msg">Enter the 6-digit code from Echo on your PC: Settings → Connect phone.</div>
  <input id="code" class="field code" inputmode="numeric" maxlength="6" autocomplete="one-time-code" style="margin-top:14px">
  <button class="btn" id="pairBtn">Connect</button><div class="msg" id="pairMsg"></div>
</section>
<main id="app" class="hidden">
  <section class="card">
    <div class="np"><img id="npArt" alt=""><div style="min-width:0;flex:1"><div class="t trunc" id="npTitle">—</div><div class="a trunc" id="npArtist"></div></div></div>
    <input type="range" id="seek" min="0" max="1000" value="0" style="margin-top:14px"><div class="times"><span id="pos">0:00</span><span id="dur">0:00</span></div>
    <div class="ctrl">
      <button class="b" id="shuffle" aria-label="Shuffle"><svg viewBox="0 0 24 24"><path d="M17 3l4 4-4 4V8h-2.2l-2.4 3-1.3-1.6L13.8 6H17V3zM3 6h4.2l9.6 12H17v-3l4 4-4 4v-3h-1.8L5.8 8H3V6zm0 10h2.8l2.3-2.9 1.3 1.6L7.2 18H3v-2z"/></svg></button>
      <button class="b" id="prev" aria-label="Previous"><svg viewBox="0 0 24 24"><path d="M6 6h2v12H6zm3.5 6L18 6v12z"/></svg></button>
      <button class="b big" id="toggle" aria-label="Play or pause"><svg id="playIcon" viewBox="0 0 24 24"><path d="M8 5v14l11-7z"/></svg></button>
      <button class="b" id="next" aria-label="Next"><svg viewBox="0 0 24 24"><path d="M16 6h2v12h-2zM6 18V6l8.5 6z"/></svg></button>
      <button class="b" id="repeat" aria-label="Repeat"><svg viewBox="0 0 24 24"><path d="M7 7h10v3l4-4-4-4v3H5v6h2V7zm10 10H7v-3l-4 4 4 4v-3h12v-6h-2v4z"/></svg></button>
    </div>
    <div style="display:flex;align-items:center;gap:10px;margin-top:16px;color:var(--text2)"><svg viewBox="0 0 24 24" style="width:18px"><path d="M3 9v6h4l5 5V4L7 9H3z"/></svg><input type="range" id="vol" min="0" max="100"></div>
  </section>
  <div class="tabs"><button class="tab on" data-tab="songs">Songs</button><button class="tab" data-tab="playlists">Playlists</button><button class="tab" data-tab="send">Send to PC</button></div>
  <section class="card" id="tab-songs"><input class="field" id="q" placeholder="Search"><div id="songs" style="margin-top:8px"></div><button class="tab" id="more" style="width:100%;margin-top:10px">More</button></section>
  <section class="card hidden" id="tab-playlists"><div id="playlists"></div></section>
  <section class="card hidden" id="tab-send">
    <div style="font-weight:700">Send songs from this phone</div><div class="msg">Choose audio files. They are added to Echo on your PC.</div>
    <input type="file" id="files" accept="audio/*,.mp3,.m4a,.flac,.wav,.ogg,.opus" multiple class="field" style="padding-top:10px;margin-top:12px">
    <div class="bar"><div id="upBar"></div></div><div class="msg" id="upMsg"></div>
  </section>
</main>
<script>
const $=(id)=>document.getElementById(id);
let token=localStorage.getItem('echoLinkToken')||'';let lib={songs:[],playlists:[]};let shown=60;let state={};
const api=(p,o={})=>fetch(p,{...o,headers:{...(o.headers||{}),Authorization:'Bearer '+token}}).then(async r=>{if(r.status===401){localStorage.removeItem('echoLinkToken');token='';show();throw new Error('unpaired')}const ct=r.headers.get('content-type')||'';return ct.includes('json')?r.json():r});
const fmt=(s)=>{s=Math.max(0,Math.floor(s||0));return Math.floor(s/60)+':'+String(s%60).padStart(2,'0')};
const art=(id)=>'/api/songs/'+id+'/artwork?size=small&token='+token;
const esc=(s)=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
function show(){$('pair').classList.toggle('hidden',!!token);$('app').classList.toggle('hidden',!token);if(token)start()}
async function pair(code){$('pairMsg').textContent='';const r=await fetch('/api/pair',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({code,device:(navigator.userAgent.match(/\\(([^;)]+)/)||[])[1]||'Phone browser'})});
 if(r.ok){token=(await r.json()).token;localStorage.setItem('echoLinkToken',token);history.replaceState(null,'','/');show()}else{$('pairMsg').textContent=r.status===429?'Too many attempts, wait a minute.':'That code is not right.'}}
$('pairBtn').onclick=()=>pair($('code').value);
const cmd=(body)=>api('/api/player',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});
$('toggle').onclick=()=>cmd({action:'toggle'});$('next').onclick=()=>cmd({action:'next'});$('prev').onclick=()=>cmd({action:'previous'});
$('shuffle').onclick=()=>cmd({action:'shuffle'});$('repeat').onclick=()=>cmd({action:'repeat'});
$('seek').onchange=(e)=>cmd({action:'seek',value:(e.target.value/1000)*(state.duration||0)});
$('vol').onchange=(e)=>cmd({action:'volume',value:e.target.value/100});
let seeking=false;$('seek').oninput=()=>seeking=true;$('seek').onchange=(e)=>{seeking=false;cmd({action:'seek',value:(e.target.value/1000)*(state.duration||0)})};
function render(p){state=p;$('npTitle').textContent=p.title||'—';$('npArtist').textContent=p.artist||'';
 $('npArt').src=p.songId&&p.artwork?art(p.songId):'';$('playIcon').innerHTML=p.playing?'<path d="M6 5h4v14H6zm8 0h4v14h-4z"/>':'<path d="M8 5v14l11-7z"/>';
 if(!seeking)$('seek').value=p.duration?Math.round((p.position||0)/p.duration*1000):0;$('pos').textContent=fmt(p.position);$('dur').textContent=fmt(p.duration);
 if(document.activeElement!==$('vol'))$('vol').value=Math.round((p.volume??1)*100);$('shuffle').classList.toggle('on',!!p.shuffle);$('repeat').classList.toggle('on',p.repeat&&p.repeat!=='off')}
let started=false;function start(){if(started)return;started=true;
 const es=new EventSource('/api/events?token='+token);es.onmessage=(e)=>{try{render(JSON.parse(e.data))}catch{}};
 setInterval(()=>{if(state.playing){state.position=(state.position||0)+1;render(state)}},1000);
 api('/api/library').then(d=>{lib=d;list();pls()})}
function list(){const q=$('q').value.trim().toLowerCase();const items=lib.songs.filter(s=>!q||(s.title+' '+s.artist+' '+(s.album||'')).toLowerCase().includes(q));
 $('songs').innerHTML=items.slice(0,shown).map(s=>'<div class="row" data-id="'+s.id+'"><img loading="lazy" src="'+(s.hasArtwork?art(s.id):'')+'" alt=""><div class="m"><div class="trunc">'+esc(s.title)+'</div><div class="a trunc">'+esc(s.artist)+'</div></div><a class="icon" title="Download" href="/api/songs/'+s.id+'/file?download=1&token='+token+'" onclick="event.stopPropagation()"><svg viewBox="0 0 24 24" style="width:18px"><path d="M11 4h2v9l3.5-3.5 1.4 1.4L12 16.8l-5.9-5.9 1.4-1.4L11 13z M5 18h14v2H5z"/></svg></a></div>').join('')||'<div class="msg">No songs</div>';
 $('more').classList.toggle('hidden',items.length<=shown);
 [...$('songs').querySelectorAll('.row')].forEach(r=>r.onclick=()=>{const ids=items.map(s=>s.id);cmd({action:'playSongs',ids,index:ids.indexOf(r.dataset.id)})})}
function pls(){$('playlists').innerHTML=lib.playlists.map(p=>'<div class="row" data-id="'+p.id+'"><div class="icon"><svg viewBox="0 0 24 24" style="width:18px"><path d="M3 6h12v2H3zm0 4h12v2H3zm0 4h8v2H3zm14-8h4v2h-2v8a3 3 0 1 1-2-2.8z"/></svg></div><div class="m"><div class="trunc">'+esc(p.name)+'</div><div class="a">'+p.songIds.length+' songs</div></div></div>').join('')||'<div class="msg">No playlists</div>';
 [...$('playlists').querySelectorAll('.row')].forEach(r=>r.onclick=()=>cmd({action:'playPlaylist',id:r.dataset.id}))}
$('q').oninput=()=>{shown=60;list()};$('more').onclick=()=>{shown+=100;list()};
document.querySelectorAll('.tab[data-tab]').forEach(b=>b.onclick=()=>{document.querySelectorAll('.tab[data-tab]').forEach(x=>x.classList.toggle('on',x===b));['songs','playlists','send'].forEach(t=>$('tab-'+t).classList.toggle('hidden',t!==b.dataset.tab))});
$('files').onchange=async(e)=>{const files=[...e.target.files];let done=0,added=0;for(const f of files){$('upMsg').textContent='Sending '+(done+1)+' of '+files.length+': '+f.name;
 const meta={fileName:f.name};try{const r=await api('/api/upload?meta='+encodeURIComponent(JSON.stringify(meta)),{method:'POST',body:f});if(r&&!r.duplicate)added++}catch{}
 done++;$('upBar').style.width=(done/files.length*100)+'%'}$('upMsg').textContent=added+' songs added to Echo on your PC.';api('/api/library').then(d=>{lib=d;list()})};
const pre=new URLSearchParams(location.search).get('code');if(!token&&pre){$('code').value=pre;pair(pre)}
show();
</script></body></html>`;
}
