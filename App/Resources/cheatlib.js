/* ---- mGBA cheat file format + code helpers (pure functions) ---- */
const H=(v,w)=>(v>>>0).toString(16).toUpperCase().padStart(w,'0');
const T_V1='GSAv1',T_V1R='GSAv1 raw',T_V3='PARv3',T_V3R='PARv3 raw';
const TYPES=[T_V1,T_V1R,T_V3,T_V3R];
function addrReal(a){const o=a&0xFFFFFF,r=a>>>24,z={0:[0,-0x80,-0x80],2:[0x40000,-0x40,0x20],3:[0x8000,-0x40,0x20],4:[0x400,-0x80,0x10],7:[0x400,-0x80,-8],6:[0x18000,-0x80,-8],5:[0x400,-0x80,-8]}[r];
  if(r===0)return -0x80;if(z)return o>z[0]?z[1]:z[2];if(r>=8&&r<=13)return -8;if(r===14||r===15)return o>0x10000?-0x80:-8;return -0xC0}
function tea(a,b,s){let sum=0xC6EF3720;for(let i=0;i<32;i++){
  b=(b-(((a<<4)+s[2]>>>0)^((a+sum)>>>0)^(((a>>>5)+s[3])>>>0)))>>>0;
  a=(a-(((b<<4)+s[0]>>>0)^((b+sum)>>>0)^(((b>>>5)+s[1])>>>0)))>>>0;sum=(sum-0x9E3779B9)>>>0}return[a,b]}
function probV1(a,b){let p=0;if(b===0x001DC0DE)return 256;const ad=a&0xFFFFFFF;switch(a>>>28){
  case 0:p+=32;if(b&0xFFFFFF00)p-=16;return p+addrReal(ad);
  case 1:p+=32;if(b&0xFFFF0000)p-=16;return p+addrReal(ad);
  case 2:return 32+addrReal(ad);
  case 6:p+=32;if(b&0xCFFF0000)p-=16;return p;
  case 8:return 16;
  case 13:p+=32;if(b&0xFFFF0000)p-=16;return p+addrReal(ad);
  case 14:p+=32+addrReal(b);if(a&0x0F000000)p-=16;return p;
  case 15:p+=32;if(b&0xFFFF0000)p-=16;return p;default:return -64}}
const parAddr=x=>((x&0xFFFFF)|((x<<4)&0x0F000000))>>>0;
function probV3(a,b){if(b===0x001DC0DE)return 256;if(a===0xDEADFACE&&!(b&0xFFFF0000))return 256;let p=0;
  if(!a){p=64;const k=(b&0xFE000000)>>>0;if(k===0x80000000||k===0x82000000||k===0x84000000)return p+addrReal(parAddr(b));
    if([0x18000000,0x1A000000,0x1C000000,0x1E000000].includes(k))return p;
    if([0,0x08000000,0x10000000,0x12000000,0x14000000,0x40000000,0x60000000].includes(k))return b&0x01000000?p-64:p;return p-64}
  const w=((a&0x06000000)>>>25)*0+(8<<((a&0x06000000)>>>25)),raw=(a&0x06000000)>>>22;
  if(a&0x38000000){p=32;if(raw>=24)return 0;if(b&~((1<<raw)-1))p-=16;return p}
  const ad=parAddr(a);p=32;const base=(a&0xC0000000)>>>0;
  if(base===0xC0000000)return p;if(base===0x80000000&&(b&~((1<<raw)-1)))p-=16;p+=addrReal(ad);return a&0x01000000?0:p}
const S1=[0x09F4FBBD,0x9681884A,0x352027E9,0xF3DEE5A7],S3=[0x7AA9648F,0x7FAE6994,0xC0EFAAD5,0x42712C57];
/* same order and same tie-breaking as mGBA's own auto-detect */
function detect(line){const[a,b]=line.split(' ').map(x=>parseInt(x,16));let best=-1e9,t='';
  for(const[k,p]of[[T_V1,probV1(...tea(a,b,S1))],[T_V3,probV3(...tea(a,b,S3))],[T_V1R,probV1(a,b)],[T_V3R,probV3(a,b)]])if(p>best){best=p;t=k}return t}
const is88=l=>/^[0-9A-F]{8} [0-9A-F]{8}$/i.test(l);
function lineOk(l,sys){return sys==='NDS'?is88(l):sys==='GBA'?/^[0-9A-F]{8}( [0-9A-F]{4}| [0-9A-F]{8}|:([0-9A-F]{2}|[0-9A-F]{4}|[0-9A-F]{8}))$/i.test(l):/^([0-9A-F]{8}|[0-9A-F]{6}-[0-9A-F]{2}|[0-9A-F]{3}-[0-9A-F]{3}(-[0-9A-F]{3})?)$/i.test(l)}
/* turn whatever a website gives you into lines mGBA accepts */
function tidy(text,sys){const good=[],bad=[];
  if(sys==='NDS'){const t=text.toUpperCase().replace(/[+:,]/g,' ').split(/\s+/).filter(Boolean).flatMap(x=>/^[0-9A-F]{16}$/.test(x)?[x.slice(0,8),x.slice(8)]:[x]);
    for(const x of t)if(!/^[0-9A-F]{8}$/.test(x))bad.push(x);
    if(!bad.length&&t.length%2)bad.push('there\'s an odd number of blocks, so part of the code is missing');
    if(!bad.length)for(let i=0;i<t.length;i+=2)good.push(t[i]+' '+t[i+1]);return{good,bad}}
  for(let raw of text.replace(/\+/g,'\n').split(/[\r\n]+/)){let s=raw.trim().toUpperCase();if(!s)continue;
    if(lineOk(s,sys)){good.push(s);continue}
    let t=s.split(/[\s]+/);
    if(sys==='GBA'){t=t.flatMap(x=>/^[0-9A-F]{16}$/.test(x)?[x.slice(0,8),x.slice(8)]:/^[0-9A-F]{12}$/.test(x)?[x.slice(0,8),x.slice(8)]:[x]);
      let ok=t.length%2===0,out=[];for(let i=0;ok&&i<t.length;i+=2){const l=t[i]+' '+t[i+1];lineOk(l,sys)?out.push(l):ok=false}
      if(ok){good.push(...out);continue}
      if(t.length===1&&/^[0-9A-F]{4,8}$/.test(s)&&good.length&&/^[0-9A-F]{8}$/.test(good[good.length-1])){good[good.length-1]+=' '+s;continue}
      if(/^[0-9A-F]{8}$/.test(s)){good.push(s);continue}
    }else if(t.every(x=>lineOk(x,sys))){good.push(...t);continue}
    bad.push(raw.trim())}
  if(sys==='GBA')for(let i=good.length-1;i>=0;i--)if(!lineOk(good[i],sys))bad.push(...good.splice(i,1));
  return{good,bad}}
function parseFile(text,sys){if(/^\uFEFF/.test(text))text=text.slice(1);
  if(/^\s*cheats = /.test(text)||/^\s*\[/.test(text))throw new Error('This is a RetroArch or EZ-Flash cheat list, not an mGBA .cheats file.');
  const sets=[];let cur=null,off=false,type='',carry='';
  for(const raw of text.split(/\r?\n/)){const l=raw.trim();if(!l)continue;
    if(l[0]==='#'){cur={n:l.slice(1).trim(),on:!off,t:type||carry,l:[]};off=false;sets.push(cur)}
    else if(l[0]==='!'){const d=l.slice(1).trim();if(d.toLowerCase()==='disabled')off=true;else if(d.toLowerCase()==='reset')type='';else if(TYPES.includes(d))type=d}
    else{if(!cur){cur={n:'',on:!off,t:type,l:[]};off=false;sets.push(cur)}cur.l.push(l);if(sys==='GBA'&&!cur.t&&is88(l))cur.t=detect(l)}
    if(cur&&cur.t)carry=cur.t}
  return sets}
/* codes with no hook and no encryption state go first, so a pasted master code can never affect them */
const plain=s=>s.l.every(l=>/^[0-9A-F]{8}:/i.test(l))||(s.t===T_V3R&&s.l.every(l=>/^4[02]/.test(l)));
function writeFile(sets){const o=[];
  for(const s of[...sets.filter(plain),...sets.filter(s=>!plain(s))]){if(!s.on)o.push('!disabled');if(s.t)o.push('!'+s.t);o.push('# '+s.n.replace(/[\r\n]+/g,' ').trim());o.push(...s.l)}
  return o.length?o.join('\n')+'\n':''}
/* pickers */
function itemLines(i,slot,id,qty){const k=slot-1;
  if(i.k==='abs'){const a=i.o+4*k;return[H(a,8)+':'+H(id,4),H(a+2,8)+':'+H(qty,4)]}
  if(i.k==='ptr'){const w=(i.o+4*k)/2;return[H(i.p,8)+' '+H(w,4)+H(id,4),H(i.p,8)+' '+H(w+1,4)+H(qty,4)]}
  const a=i.o+2*k,g=(a,v)=>'01'+H(v,2)+H(a&255,2)+H(a>>8,2);return[g(a,id),g(a+1,qty)]}
function freeSlot(i,sets){const used=new Set(sets.flatMap(s=>s.l.map(l=>i.k==='gb'?l.slice(4):i.k==='ptr'?l.slice(0,13):l.slice(0,8))));
  for(let s=1;s<=i.max;s++){const l=itemLines(i,s,0,0)[0],key=i.k==='gb'?l.slice(4):i.k==='ptr'?l.slice(0,13):l.slice(0,8);if(!used.has(key))return s}return 0}
function wildLines(w,id,lvl){const g=(a,v)=>'01'+H(v,2)+H(a&255,2)+H(a>>8,2);
  if(w.k==='g2')return[g(w.a,id)];
  if(w.k==='g1')return[g(w.a,id),...(lvl?[g(w.l,lvl)]:[])];
  const a=Math.min(id,255),b=id-a,[rs,rl]=w.r,[os,ol]=w.o,L=(o,h)=>H(w.a+o,8)+':'+H(h,4);
  return[L(os,0x2000|rs<<8|a),L(os+2,0x3000|rs<<8|b),...(lvl?[L(ol,0x2000|rl<<8|lvl)]:[])]}