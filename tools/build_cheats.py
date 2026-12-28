"""Builds App/Resources/cheats.json from: data.json (Pokemon, from pret symbol maps) and the libretro cheat + no-intro databases.
usage: build_cheats.py data.json path/to/libretro-database"""
import sys,re,json,os,html,collections
data=json.load(open(sys.argv[1]));DB=sys.argv[2]
S=[('GBA','Nintendo - Game Boy Advance'),('GB','Nintendo - Game Boy'),('GBC','Nintendo - Game Boy Color')]
def key(t):
    t=re.sub(r'[\(\[].*','',t).lower().replace('&','and').replace(' _ ',' and ')
    t=re.sub(r"[^a-z0-9]+",' ',t).strip()
    w=t.split(); w=[x for x in w if x not in('the','version')]
    return ' '.join(w)
def regions(n):
    r=set()
    for g in re.findall(r'\(([^)]*)\)',n):
        for x in re.split(r'[,/ ]+',g):
            if x in('USA','US','Europe','Japan','Australia','World','Germany','France','Spain','Italy'): r.add({'US':'USA'}.get(x,x))
    return {'USA','Europe','Japan'} if 'World' in r else r
dat=collections.defaultdict(list)
for s,n in S:
    for g in re.findall(r'\ngame \((.*?)\n\)',open(f'{DB}/metadat/no-intro/{n}.dat',encoding='utf8').read(),re.S):
        nm=re.search(r'name "(.*?)"',g)[1]; ser=re.search(r'serial "(.*?)"',g); crc=re.search(r'crc ([0-9A-F]{8})',g)
        if '(Beta' in nm or '(Proto' in nm or not crc: continue
        dat[s,key(nm)].append((nm,(ser[1][:4] if ser and len(ser[1])>=4 else ''),crc[1],regions(nm)))
def lines(code,gba):
    code=code.strip()
    if '?' in code or 'X' in code.upper() or not code: return None
    if gba:
        t=[x for x in re.split(r'[+\s]+',code) if x];o=[];i=0
        while i<len(t):
            if len(t[i])==12: o.append(t[i][:8]+' '+t[i][8:]);i+=1;continue
            if len(t[i])==16: o.append(t[i][:8]+' '+t[i][8:]);i+=1;continue
            if i+1<len(t) and len(t[i])==8 and len(t[i+1]) in(4,8): o.append(t[i]+' '+t[i+1]);i+=2;continue
            return None
        return [x.upper() for x in o] if all(re.fullmatch('[0-9A-Fa-f ]+',x) for x in o) and len({len(x) for x in o})==1 else None
    if re.fullmatch(r'[0-9A-Fa-f]{3}\+[0-9A-Fa-f]{3}(\+[0-9A-Fa-f]{3})?',code): code=code.replace('+','-')
    o=[x for x in re.split(r'[+\s]+',code) if x]
    return [x.upper() for x in o] if all(re.fullmatch(r'[0-9A-Fa-f]{8}|[0-9A-Fa-f]{3}-[0-9A-Fa-f]{3}(-[0-9A-Fa-f]{3})?',x) for x in o) else None
import hashlib
BAD=set(open(os.path.dirname(os.path.abspath(__file__))+'/engine_rejects.txt').read().split())
SKIP=re.compile(r'master code|must be on|anti dma|enable code|enabler|^enable \(|^\(?m\)?$|modif|^\W*$|\?|editor',re.I)
known={key(g['n']) for g in data['games']}|{'pokemon '+key(g['n']) for g in data['games']}
main=re.compile(r'^pokemon (emerald|firered|fire red|leafgreen|leaf green|ruby|sapphire|red|blue|yellow|gold|silver|crystal)\b')
other={}
stats=collections.Counter()
for s,n in S:
    d=f'{DB}/cht/{n}'
    for f in sorted(os.listdir(d)):
        if not f.endswith('.cht') or '(Demo)' in f or key(f[:-4]) in known: continue
        k=key(f[:-4]); 
        if main.match(k): continue
        t=open(f'{d}/{f}',encoding='utf8',errors='replace').read()
        de=dict(re.findall(r'cheat(\d+)_desc = "(.*)"',t));co=dict(re.findall(r'cheat(\d+)_code = "(.*)"',t))
        cs=[];seen=set()
        for i in sorted(de,key=int):
            nm=html.unescape(de[i]).replace('\ufffd','').strip()
            if SKIP.search(nm) or 'Ã' in nm: stats['skipped']+=1;continue
            l=lines(co.get(i,''),s=='GBA')
            if not l or len(l)>120 or hashlib.md5('\n'.join(l).encode()).hexdigest() in BAD: stats['unreadable']+=1;continue
            if nm.lower() in seen: continue
            seen.add(nm.lower());cs.append({'n':nm[:90],'l':l})
            if len(cs)>=120: break
        if not cs: continue
        reg=regions(f)or{'USA'}
        # GB and GBC databases overlap, so look in both
        cand=[e for q in((s,) if s=='GBA' else('GB','GBC')) for e in dat.get((q,k),[])]
        ex=[e for e in cand if e[3]&reg] 
        rec=other.setdefault((s,k,tuple(sorted(reg))),{'n':re.sub(r'\s*\((Code ?Breaker|Game ?Shark|Action Replay|Game Genie|Xploder)[^)]*\)','',f[:-4]).strip(),'s':s,'k':k,'ids':[],'c':[]})
        ids=set(rec['ids'])|{e[1] if s=='GBA' else e[2] for e in ex if (e[1] if s=='GBA' else e[2])}
        rec['ids']=sorted(ids); have={c['n'].lower() for c in rec['c']}
        rec['c']+=[c for c in cs if c['n'].lower() not in have]
rec=[r for r in other.values()]
# The database only has a master code for this one, so these are from published code lists.
rec.append({'n':'Super Mario Advance 2 - Super Mario World (USA)','s':'GBA','k':key('Super Mario Advance 2 - Super Mario World'),'ids':['AA2E','AA2P'],'c':[{'n':a,'l':b.split('+')} for a,b in {
 'Infinite Lives':'330042BC 0063','Invulnerable':'3300402D 0003','Infinite Time':'330054E4 0009','Always Star Power':'330054D0 00FF','Have 5 Dragon Coins':'330054CB 0005','Constant Charged Super Jumps':'33001C7F 003C',
 'Always Cape Mario':'9FFEA16C F4FACBE2','Always Fire Mario':'B01020C1 1D5B15E4','Always Big Mario':'3DF9EB6A 0B8686A5','Always Small Mario':'BDB1A787 F6F37968',
 'Mario Bros: Infinite Lives':'33004669 0063','Mario Bros: Invulnerable':'33006045 0001','Mario Bros: Max Score':'83004220 869F+83004222 0001'}.items()]})
json.dump({'games':data['games'],'lists':data['lists'],'other':rec},open('App/Resources/cheats.json','w'),ensure_ascii=False,separators=(',',':'))
print(len(rec),'other games',sum(len(r['c']) for r in rec),'codes; with exact ids:',sum(bool(r['ids']) for r in rec),stats,os.path.getsize('App/Resources/cheats.json')//1024,'KB')
for r in rec:
    if re.search('minish|mario advance',r['k']): print(r['n'],r['ids'],len(r['c']),[c['n'] for c in r['c']][:6])
print([r['n'] for r in rec if not r['ids']][:25])
