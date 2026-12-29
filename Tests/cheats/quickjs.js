const fs=require('fs'),R='App/Resources/',D=JSON.parse(fs.readFileSync(R+'cheats.json'));
const A=new Function(fs.readFileSync(R+'cheatlib.js','utf8')+fs.readFileSync(R+'cheatapp.js','utf8')+';return{load,probes,match,parse,write,toggle,addOwn,addItem,addWild,findCodes,addFound,searchFor,fileLink}')();A.load(JSON.stringify(D));
const calls=[],add=(f,...a)=>calls.push([f,a]);const info=(g)=>JSON.stringify({sys:g.s,code:(g.h||'').slice(0,4),rev:(g.h||'').slice(4),title:g.s==='GBA'?'':g.h||'',sha1:(g.sha||'').split(',')[0],crc:'',name:g.n+' é.gba',probe:[]});
for(const g of D.games){const i=info(g);add('probes',i);add('match',i);if(g.i)add('addItem','[]',i,44,'Pokémon “x”',99);if(g.w)add('addWild','[]',i,25,'Pikachu',50);
  for(const c of g.c.slice(0,12))add('toggle','[]',JSON.stringify(c),g.s);
  const s=JSON.stringify(g.c.slice(0,30).map(c=>({n:c.n,on:true,t:c.t||'',l:c.l})));add('write',s);add('parse',A.write(s),g.s)}
for(const o of D.other.filter((_,i)=>i%9===0))add('match',JSON.stringify({sys:o.s,code:o.s==='GBA'?o.ids[0]||'':'',rev:'0',title:'',sha1:'',crc:o.s==='GBA'?'':o.ids[0]||'',name:o.n+'.zip',probe:[]}));
add('addOwn','[]','A','330042BC+0063 74000130 02BB','GBA');add('addOwn','[]','','hello','GBA');add('addOwn','[]','gg','00A-17B-C49\n01630AD0','GBC');add('parse','cheats = 1','GBA');
const page='<html><script>x</script>'+'<div class="a"><p>Some <b>text</b> &amp; more 1234</p></div>\n'.repeat(6000)+'<h3>Walk &eacute;:</h3><p>94000130 FCFF0000<br>12060C20 00002000</p>';
add('findCodes',page,'NDS');add('findCodes','Lives\n330042BC 0063\nCape: 9FFEA16C F4FACBE2','GBA');add('findCodes','cheats = 1\ncheat0_desc = "M"\ncheat0_code = "02000000+00000001"','NDS');add('addFound','[]','[{"n":"é","l":["02000000 00000001"]}]','NDS');add('searchFor','Pokémon X','NDS');add('fileLink','github.com/a/b/blob/m/c.txt');
const call=([f,a])=>{try{return String(A[f](...a)).replace(/\n/g,'~')}catch{return'<null>'}};
fs.writeFileSync(process.argv[2]+'/calls.txt',calls.map(([f,a])=>f+'\t'+JSON.stringify(a)).join('\n'));fs.writeFileSync(process.argv[2]+'/node.txt',calls.map(call).join('\n')+'\n');console.log(calls.length+' calls');
