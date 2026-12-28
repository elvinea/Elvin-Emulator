// Writes every built-in cheat, picker code and tidy() sample as .cheats text, one file per system, for check.c
const fs=require('fs'),L=new Function(fs.readFileSync('App/Resources/cheatlib.js','utf8')+';return{writeFile,parseFile,tidy,itemLines,wildLines,freeSlot,detect,is88}')();
const D=JSON.parse(fs.readFileSync('App/Resources/cheats.json')),out={GBA:[],GB:[]};let n=0,bad=0;
const put=(sys,g,name,l,t)=>{if(sys==='GBA'&&!t){const f=l.find(L.is88);if(f)t=L.detect(f)}const text=L.writeFile([{n:name,on:true,t:t||'',l}]);
  const back=L.parseFile(text,sys==='GBA'?'GBA':'GBC');if(back.length!==1||back[0].l.join()!==l.join()||back[0].n!==name.trim()){bad++;console.log('ROUNDTRIP',g,name)}
  out[sys==='GBA'?'GBA':'GB'].push(text);n++};
for(const g of D.games){for(const c of g.c)put(g.s,g.n,c.n,c.l,c.t);
  if(g.i)for(const s of[1,2,g.i.max])put(g.s,g.n,'item '+s,L.itemLines(g.i,s,44,99),g.i.t);
  if(g.w)for(const id of[1,151,251,g.s==='GBA'?411:200])put(g.s,g.n,'wild '+id,L.wildLines(g.w,id,g.w.k==='g2'?0:50),'')}
for(const g of D.other)for(const c of g.c)put(g.s,g.n,c.n,c.l,'');
for(const k in out)fs.writeFileSync(process.argv[2]+'/'+k+'.txt',out[k].join('\x01'));
console.log(n+' cheats exported, '+bad+' round-trip problems');process.exit(bad?1:0)
