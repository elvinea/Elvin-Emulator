const fs=require('fs'),assert=require('assert'),R='App/Resources/';
const A=new Function(fs.readFileSync(R+'cheatlib.js','utf8')+fs.readFileSync(R+'cheatapp.js','utf8')+';return{load,dsPick,probes,match,parse,write,toggle,addOwn,addItem,addWild,findCodes,addFound,searchFor,fileLink}')();
A.load(fs.readFileSync(R+'cheats.json','utf8'));const m=r=>JSON.parse(A.match(JSON.stringify(Object.assign({sys:'GBA',code:'',rev:'0',title:'',sha1:'',crc:'',name:'',probe:[]},r)))),show=(n,x)=>console.log(n.padEnd(14),x.kind.padEnd(10),x.cheats.length,'cheats',x.items.length,'items',x.species.length,'species |',x.title,'|',x.note.slice(0,60));
const B5=Array(11).fill(0xB570);let x;
x=m({code:'BPEE',sha1:'f3ae088181bf583e55daf962a92bb46f4f1d07b7',name:'Pokemon - Emerald.zip'});show('Emerald',x);assert(x.kind==='exact'&&x.items.length>300);
x=m({code:'BPRE',sha1:'x',probe:B5,name:'FireRed'});show('FireRed hack',x);assert(x.kind==='hackfit');
x=m({code:'BPRE',sha1:'x',probe:[1,...B5]});show('other hack',x);assert(x.kind==='hack');
x=m({code:'BPGE',rev:'1',sha1:'7862c67bdecbe21d1d69ce082ce34327e1c6ed5e'});show('LeafGreen 1.1',x);assert(x.kind==='exact'&&/v1\.1/.test(x.title));
x=m({code:'BZME',name:'Legend of Zelda, The_ The Minish Cap.zip'});show('Minish US',x);assert(x.cheats.length===16&&!x.note);
x=m({code:'BZMP'});show('Minish EU',x);assert(/another region/.test(x.note));
x=m({code:'AA2E',name:'Super Mario Advance 2_ Super Mario World.zip'});show('SMA2',x);assert(x.cheats.length===13);
x=m({code:'AX4P',name:'Super Mario Advance 4 - Super Mario Bros 3 (E).zip'});show('SMA4 (E)',x);assert(x.cheats.length>50&&/another region/.test(x.note));
x=m({sys:'GB',title:'POKEMON RED',sha1:'ea9bcae617fdf159b045185467ae58b2e4a48b9a'});show('Red',x);assert(x.kind==='exact');
x=m({sys:'GBC',title:'ZELDA',crc:'00000000',name:"Legend of Zelda, The - Link's Awakening DX (USA, Europe).gbc"});show('Zelda DX',x);assert(x.cheats.length);
x=m({code:'ZZZZ',name:'My homebrew.gba'});show('unknown',x);assert(x.kind==='none');
const em=JSON.stringify({sys:'GBA',code:'BPEE',rev:'0',title:''});let s='[]';
s=A.toggle(s,JSON.stringify({n:'Walk',l:['0800019C:2063'],t:''}),'GBA');assert(JSON.parse(s)[0].on);s=A.toggle(s,JSON.stringify({n:'Walk',l:[]}),'GBA');assert(!JSON.parse(s)[0].on);
s=JSON.stringify(JSON.parse(A.addItem(s,em,68,'Rare Candy',999)).sets);s=JSON.stringify(JSON.parse(A.addItem(s,em,1,'Master Ball',99)).sets);assert(/slot 1/.test(s)&&/slot 2/.test(s));
s=JSON.stringify(JSON.parse(A.addWild(s,em,150,'Mewtwo',70)).sets);s=JSON.stringify(JSON.parse(A.addWild(s,em,151,'Mew',5)).sets);assert(!/Mewtwo/.test(s)&&/Mew Lv 5/.test(s));
assert(JSON.parse(A.addOwn(s,'a','hello','GBA')).error);s=JSON.stringify(JSON.parse(A.addOwn(s,'Walk','330042BC+0063','GBA')).sets);assert(/Walk 2/.test(s));
const t=A.write(s);assert.deepStrictEqual(JSON.parse(A.parse(t,'GBA')).map(c=>c.n+c.on).sort(),JSON.parse(s).map(c=>c.n+c.on).sort());
/* DS */
const z=require('zlib'),f=fs.readFileSync(R+'cheats-ds.bin'),zn=f.readUInt32LE(0),ix=z.inflateRawSync(f.subarray(8,8+zn)).toString();assert(Buffer.byteLength(ix)===f.readUInt32LE(4));
const ds=(code,rev)=>{const k=JSON.parse(A.dsPick(ix,code,String(rev)));if(!k)return m({sys:'NDS',code});const[o,n,u]=k.at,c=z.inflateRawSync(f.subarray(8+zn+o,8+zn+o+n));assert(c.length===u);return m({sys:'NDS',code,ds:c.toString(),dsTitle:k.title,dsExact:k.exact})};
for(const[c,r]of[['CPUE',0],['CPUE',10],['ADAE',5],['APAE',13],['IPKE',0],['IPGE',10],['IRBO',0],['IRAO',0],['IREO',0],['IRDO',0],['C2SE',0]]){x=ds(c,r);show(c+' rev '+r,x);assert(x.cheats.length>1000&&!x.note&&x.cheats.some(q=>q.p===1)&&new Set(x.cheats.map(q=>q.n.toLowerCase())).size===x.cheats.length)}
assert(ds('CPUE',7).note);assert(ds('ZZZZ',0).kind==='none');
x=ds('CPUE',0);s=A.toggle('[]',JSON.stringify(x.cheats.find(q=>q.p===1)),'NDS');const w=A.write(s);assert(/# Walk Through Walls\n94000130 FCFD0200/.test(w)&&JSON.parse(A.parse(w,'NDS'))[0].l.length===JSON.parse(s)[0].l.length);
let own=JSON.parse(A.addOwn('[]','','94000130 FFFB0000\n62101D2C+00000000 D200000000000000','NDS')).sets;assert(own[0].l.length===3&&own[0].l[2]==='D2000000 00000000');assert(/missing/.test(JSON.parse(A.addOwn('[]','','94000130 FFFB0000 12','NDS')).error+'missing'));assert(JSON.parse(A.addOwn('[]','','94000130 FFFB0000 02000000','NDS')).error);assert(JSON.parse(A.addOwn('[]','','94000130 XXXX0000','NDS')).error);
let all=0;for(const[c,v]of Object.entries(JSON.parse(ix)))for(const e of v){const q=ds(c,e[0]);assert(q.cheats.length&&q.cheats.every(k=>k.l.every(l=>/^[0-9A-F]{8} [0-9A-F]{8}$/.test(l))),c);all+=q.cheats.length}console.log(all,'DS cheats read back');

/* codes from the web */
const F=(t,y)=>JSON.parse(A.findCodes(t,y));
x=F('<html><head><title>x</title><script>var a="94000130 FFFB0000"</script></head><body><h2>Pok&eacute;mon Cheats</h2><p>Some words 12345678 about it</p><h3>Walk Through Walls:</h3><p>94000130 FCFF0000<br>12060C20 00002000<br/>D2000000 00000000</p><p><b>Max Money</b> (Press L+R)</p><pre>94000130 FCFF0000 62101D40 00000000\nB2101D40 00000000 00000090 000F423F D2000000 00000000</pre></body></html>','NDS');
assert.deepStrictEqual(x.map(c=>[c.n,c.l.length]),[['Walk Through Walls',3],['Max Money (Press L+R)',5]]);
x=F('Infinite Lives\n330042BC 0063\n\nMaster code:\n0000295F 000A\n101DC9D4 0007\nHave cape: 9FFEA16C F4FACBE2','GBA');assert.deepStrictEqual(x.map(c=>[c.n,c.l.length]),[['Infinite Lives',1],['Master code',2],['Have cape',1]]);
x=F('cheats = 2\n\ncheat0_desc = "Money"\ncheat0_code = "02000000+00000001"\ncheat1_desc = "Bad"\ncheat1_code = "02000000"','NDS');assert.deepStrictEqual(x,[{n:'Money',l:['02000000 00000001']}]);
x=F('<codelist><game><name>P</name><cheat><name>Shiny</name><note>Hold L</note><codes>94000130 FDFF0000 02000000 00000001</codes></cheat></game></codelist>','NDS');assert(x.length===1&&x[0].l.length===2);
x=F('Inf HP\n01630AD0\nMoon jump\n00A-17B-C49','GBC');assert.deepStrictEqual(x.map(c=>c.n),['Inf HP','Moon jump']);
assert(!F('Call us on 0800 123456 or 01223 555666. Posted 2024-12-29 10:15. Order 12345678','NDS').length);assert(!F('<p>hello</p>','GBA').length);
s=JSON.stringify(JSON.parse(A.addFound(JSON.stringify([{n:'A',on:true,t:'',l:['02000000 00000001']}]),JSON.stringify([{n:'A',l:['02000004 00000001']},{n:'',l:['02000008 00000001']}]),'NDS')).sets);assert.deepStrictEqual(JSON.parse(s).map(c=>[c.n,c.on]),[['A',true],['A 2',false],['Code from the web',false]]);
assert(A.fileLink('github.com/a/b/blob/main/x y.txt')==='https://raw.githubusercontent.com/a/b/main/x y.txt');assert(/Platinum%20DS%20Action/.test(A.searchFor('Pokemon Platinum','NDS')));
{const T=Date.now();for(const n of['Pokemon - Platinum Version (USA)']){const f='/home/claude/src/db/cht/Nintendo - Nintendo DS/'+n+'.cht';if(fs.existsSync(f)){x=F(fs.readFileSync(f,'utf8'),'NDS');assert(x.length>1900);console.log(x.length+' codes read from a RetroArch list in '+(Date.now()-T)+'ms')}}
 const big='<p>'+'lorem ipsum 1234 <b>dolor</b> '.repeat(60000)+'</p>';const t0=Date.now();F(big,'NDS');assert(Date.now()-t0<3000,'slow on a big page')}
console.log('all cheat matching checks passed');
