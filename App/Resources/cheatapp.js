/* Glue between the app and cheatlib.js. Everything goes in and out as JSON text. */
let DB=null;
const load=t=>{DB=JSON.parse(t);return DB.games.length+DB.other.length};
const nameKey=t=>t.replace(/\.[^.]{2,4}$/,'').replace(/[\(\[].*/,'').toLowerCase().replace(/&/g,'and').replace(/ _ /g,' and ').replace(/[^a-z0-9]+/g,' ').trim().split(' ').filter(w=>w&&w!=='the'&&w!=='version').join(' ');
const known=r=>r.sys==='GBA'?DB.games.find(g=>g.s==='GBA'&&g.h&&(r.code+r.rev).startsWith(g.h)):DB.games.find(g=>g.s!=='GBA'&&g.h&&r.title.startsWith(g.h));
/* addresses of functions the built-in cheats rely on, so the app can look at the ROM there */
const probes=j=>{const g=known(JSON.parse(j));return JSON.stringify(g&&g.fn||[])};
/* DS cheats live in cheats-ds.bin, one packed chunk per game. Picks the chunk for a game code and revision from the file's index. */
function dsPick(index,code,rev){const e=JSON.parse(index)[code];if(!e)return'null';const x=e.find(v=>v[0]===+rev);return JSON.stringify({at:(x||e[0]).slice(2),title:(x||e[0])[1],exact:!!x})}
function dsMatch(r){const none=!r.ds,known=none?[]:JSON.parse(r.ds);
  return JSON.stringify({title:r.dsTitle||'',kind:none?'none':'community',items:[],species:[],itemMax:0,wildLevel:false,wildHelp:'',
    note:none?'No ready-made cheats for this game yet. You can paste your own Action Replay codes below.':r.dsExact?'':'These codes were written for another version of this game, so some may do nothing or crash it. Make a save state first.',
    cheats:known.map(([n,c,d,p,h])=>({n,c,d,p,t:'',l:h.match(/.{16}/g).map(x=>x.slice(0,8)+' '+x.slice(8))}))})}
/* r: {sys,code,rev,title,sha1,crc,name,probe:[halfwords]} */
function match(j){const r=JSON.parse(j);if(r.sys==='NDS')return dsMatch(r);const g=known(r),done=(title,kind,note,cheats,x={})=>JSON.stringify({title,kind,note,cheats,items:x.items||[],species:x.species||[],itemMax:x.itemMax||0,wildLevel:!!x.wildLevel,wildHelp:x.wildHelp||''});
  if(g){const clean=!g.sha||g.sha.split(',').includes(r.sha1);
    const fits=(r.probe||[]).length>5&&r.probe.every(v=>(v>>>8)===0xB5);
    const kind=clean?(g.sha?'exact':'community'):fits?'hackfit':'hack';
    const note=kind==='exact'?'Exact match. The built-in cheats fit this copy.':kind==='community'?'':kind==='hackfit'?'This is a changed copy of '+g.n+', probably a ROM hack, but the parts the cheats use look the same. Make a save state before trying one.':'This isn\'t an original '+g.n+'. It\'s probably a ROM hack or another version, so the built-in cheats could crash it. Make a save state first.';
    return done(g.n,kind,note,g.c.map(c=>({n:c.n,c:c.c==='Community'?'Published codes':c.c,d:c.d||'',l:c.l,t:c.t||''})),{items:g.i?DB.lists[g.il]:[],species:g.w?DB.lists[g.sl]:[],itemMax:g.i?(g.s==='GBA'?999:99):0,wildLevel:g.w&&g.w.k!=='g2',
      wildHelp:!g.w?'':g.w.k==='g1'?'The battle starts as soon as you step. Switch it off once the battle begins, or it starts again.':g.w.k==='g2'?'Every wild encounter becomes this Pokémon, at the area\'s usual level.':'Every grass, cave, surf and fishing encounter becomes this Pokémon.'})}
  const same=o=>r.sys==='GBA'?o.s==='GBA':o.s!=='GBA',id=r.sys==='GBA'?r.code:r.crc,k=nameKey(r.name);
  let hit=id?DB.other.filter(o=>same(o)&&o.ids.includes(id)):[],how='';
  if(!hit.length&&r.sys==='GBA'&&/^[A-Z0-9]{4}$/.test(r.code)){hit=DB.other.filter(o=>o.s==='GBA'&&o.ids.some(i=>i.slice(0,3)===r.code.slice(0,3)));if(hit.length)how='region'}
  if(!hit.length&&k){hit=DB.other.filter(o=>same(o)&&o.k===k);if(hit.length)how='name'}
  if(!hit.length)return done('','none','No ready-made cheats for this game yet. You can paste your own codes below.',[]);
  if(!how&&r.sys==='GBA'&&r.code[3]!=='E'&&hit.some(o=>o.ids.some(i=>i[3]==='E')))how='region';
  const seen=new Set(),cs=[];for(const o of hit)for(const c of o.c){const key=c.n.toLowerCase();if(seen.has(key))continue;seen.add(key);cs.push({n:c.n,c:'Published codes',d:'',l:c.l,t:''})}
  return done(hit[0].n,'community',how==='region'?'These codes were written for the US copy and yours is from another region, so some may do nothing.':how==='name'?'Matched by name only, so check the first code works before turning on more.':'',cs)}
const parse=(t,sys)=>JSON.stringify(parseFile(t,sys));
const write=j=>writeFile(JSON.parse(j));
const typeFor=(l,sys,t)=>{if(sys!=='GBA')return'';if(t)return t;const f=l.find(is88);return f?detect(f):''};
/* add or switch a cheat. sets is the game's current list */
function toggle(js,jc,sys){const s=JSON.parse(js),c=JSON.parse(jc),i=s.findIndex(x=>x.n===c.n);if(i>=0)s[i].on=!s[i].on;else s.push({n:c.n,on:true,t:typeFor(c.l,sys,c.t),l:c.l});return JSON.stringify(s)}
function addOwn(js,name,text,sys){const s=JSON.parse(js),r=tidy(text,sys);if(!r.good.length||r.bad.length)return JSON.stringify({error:r.bad.length?'Can\'t read: '+r.bad.slice(0,3).join(', '):'Paste a code first.'});
  let n=(name||'').replace(/[\r\n]+/g,' ').trim()||'My code '+(s.length+1);const base=n;for(let i=2;s.some(x=>x.n===n);i++)n=base+' '+i;s.push({n,on:true,t:typeFor(r.good,sys,''),l:r.good});return JSON.stringify({sets:s})}
function addItem(js,jr,id,name,qty){const s=JSON.parse(js),g=known(JSON.parse(jr));const slot=freeSlot(g.i,s);if(!slot)return JSON.stringify({error:'All '+g.i.max+' slots are used. Remove an item cheat first.'});
  const gba=g.s==='GBA';s.push({n:(gba?'PC':'Bag')+' slot '+slot+': '+name+' x'+qty,on:true,t:g.i.t||'',l:itemLines(g.i,slot,id,qty)});return JSON.stringify({sets:s})}
function addWild(js,jr,id,name,lv){const s=JSON.parse(js).filter(x=>!x.n.startsWith('Wild: ')),g=known(JSON.parse(jr)),L=g.w.k==='g2'?0:Math.max(2,Math.min(100,lv));s.push({n:'Wild: '+name+(L?' Lv '+L:''),on:true,t:'',l:wildLines(g.w,id,L)});return JSON.stringify({sets:s})}
