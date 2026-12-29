"""Builds App/Resources/cheats-ds.bin from the libretro DS cheat lists and no-intro names.
usage: build_ds_cheats.py path/to/libretro-database
File: u32 packed index size, u32 unpacked size, index (raw deflate JSON), then one raw deflate JSON chunk per game.
Index: game code -> [[revision, title, offset, packed, unpacked], ...]"""
import sys,re,os,json,zlib,struct,html,collections,hashlib
DB=sys.argv[1];D=DB+'/cht/Nintendo - Nintendo DS/'
code={}
for g in re.findall(r'\ngame \((.*?)\n\)',open(DB+'/metadat/no-intro/Nintendo - Nintendo DS.dat',encoding='utf8').read(),re.S):
    n=re.search(r'name "(.*?)"',g)[1];s=re.search(r'serial "(?:[A-Z]{3}-)?(\w{4})(?:-\w+)?[", ]',g)
    if s: code[n]=s[1]
def plain(n):
    "Name without the tags the two databases disagree about, e.g. (NDSi Enhanced) or (En,Fr,De)."
    return re.sub(r'\s*\((NDSi[^)]*|DSi[^)]*|Rev [^)]*|v\d[^)]*|[A-Z][a-z](,[A-Z][a-z](-[A-Z]+)?)*)\)','',n).lower()
loose={}
for n,c in code.items():
    if '(Demo)' not in n and '(Beta' not in n: loose.setdefault(plain(n),c)
def bare(n):
    t=re.sub(r'[^a-z0-9]+',' ',re.sub(r'\(.*','',n.replace('&',' ')).lower()).strip()
    return t,set(re.findall(r'USA|Europe|Japan|Germany|France|Spain|Italy|Korea|Netherlands|Australia',n))
near=collections.defaultdict(list)
for n,c in code.items():
    if '(Demo)' not in n and '(Beta' not in n: t,r=bare(n);near[t].append((r,c))
def find(b):
    if b in code or plain(b) in loose: return code.get(b) or loose[plain(b)]
    if len(re.findall(r'\(',plain(b)))>1: return None   # a ROM hack's copy of its base game's list
    t,r=bare(b);m=[c for q,c in near[t] if q&r]
    # English Pokemon games share one code between the US and European versions
    return m[0] if m else {'pokemon diamond version':'ADAE','pokemon soulsilver version':'IPGE'}.get(t)
KEY=[(9,'L'),(8,'R'),(0,'A'),(1,'B'),(2,'SELECT'),(3,'START'),(4,'Right'),(5,'Left'),(6,'Up'),(7,'Down'),]
def buttons(w):
    """Which buttons the code waits for. 16-bit 'if equal' tests on the key registers."""
    out=[]
    for a,b in zip(w[::2],w[1::2]):
        mask=~(b>>16)&0xFFFF;want=b&0xFFFF
        if a==0x94000130: ks=[n for i,n in KEY if mask>>i&1 and not want>>i&1]
        elif a in(0x94000136,0x927FFFA8): 
            sh=0 if a==0x94000136 else 10
            ks=[n for i,n in((0+sh,'X'),(1+sh,'Y')) if mask>>i&1 and not want>>i&1]
        else: continue
        if ks and (t:='+'.join(ks)) not in out: out.append(t)
    return out
POP=[(r'^walk through walls|^walk anywhere|no ?clip',1),(r'^(have )?(max|infinite|max/infinite) (money|cash)|^money',2),(r'rare cand',3),(r'master ball',4),(r'(100%|always|guarantee|easy).*(catch|capture)|catch (rate|trainer)|capture rate',5),
     (r'^(have )?(all|max|x?\d+)\b.*\b(items|medicine|poke ?balls?|balls)\b|^all items: (medicine|poke ?balls|items|berries)',6),(r'(all|complete).*(tm|hm)',7),(r'(complete|have all|all) badges',8),(r'shiny',9),(r'(exp|experience).*(x|multipl|max|\d)|^x\d+ exp',10),
     (r'(max|infinite).*\b(hp|pp)\b',11),(r'one.?hit|1.?hit ko',12),(r'(no|disable|never).*(random|wild|encounter)|repel',13),(r'(complete|have).*(pokedex|dex)|national',14),(r'running shoes|run indoors|fast.*(text|walk|bike)|speed ?up',15),
     (r'(max|infinite).*(bp|battle points|coins)|coins',16),(r'steal|catch trainer',17),(r'instant.*(hatch|egg)|egg.*(hatch|step)|quick hatch',18),(r'instant text',19)]
SKIP=re.compile(r'wfc|wi-?fi|dns|nintendo wi|bypass code|anti.?piracy|^\(m\)$|^master code$',re.I)
def parse(f):
    t=open(D+f,encoding='utf8',errors='replace').read()
    desc=dict(re.findall(r'^cheat(\d+)_desc = "(.*)"$',t,re.M));co=dict(re.findall(r'^cheat(\d+)_code = "(.*?)"$',t,re.M|re.S))
    out=[];group='';parent='';last=False;bad=0
    for i in sorted(desc,key=int):
        n=html.unescape(desc[i]).replace('\ufffd','').strip()[:100]
        if not co.get(i,'').strip():
            parent=group if last else '';group=n;last=True;continue
        w=re.findall(r'[0-9A-Fa-f]+',co[i])
        if len(w)%2 or any(len(x)!=8 for x in w) or re.sub(r'[0-9A-Fa-f+\s]','',co[i]) or len(w)>4000: bad+=1;last=False;continue
        g=group if not parent else parent+': '+group
        if last: first=g
        last=False
        if SKIP.search(n) or SKIP.search(g): continue
        out.append([n,re.sub(r'\s*\bCodes?\b$','',g).strip() or 'Codes',''.join(w).upper()])
    return out,bad
games={};bad=0
files=sorted(os.listdir(D))
for f in files:
    b=f[:-4]
    cd=find(b)
    if not f.endswith('.cht') or not cd: continue
    c,x=parse(f);bad+=x
    if not c: continue
    m=re.search(r'\(Rev (\w+)\)',b);rev=int(m[1],16) if m and re.fullmatch('[0-9A-Fa-f]+',m[1]) else 0
    if m and m[1].isdigit(): rev=int(m[1])
    if '(Demo)' in b: rev+=1000
    games[b]=(cd,rev,c)
total=0;held=0
chunks=[];idx=collections.defaultdict(list);seen={};off=0
for b,(cd,rev,c) in sorted(games.items()):
    pk='pokemon' in b.lower()
    names=collections.Counter(n for n,_,_ in c);used=set();out=[];cnt=collections.Counter()
    for n,g,h in c:
        u=n if names[n]==1 and len(n)>3 and g!='All Items' else f'{g}: {n}'
        k=u;i=2
        while k.lower() in used: k=f'{u} ({i})';i+=1
        used.add(k.lower())
        w=[int(h[j:j+8],16) for j in range(0,len(h),8)];bt=buttons(w);held+=bool(bt)
        pop=0
        if pk:
            for r,p in POP:
                t=(n if len(n)>3 and g!='All Items' else g+': '+n).lower()
                if re.search(r,t) and cnt[p]<3: pop=p;cnt[p]+=1;break
        out.append([k,g,('Press '+' or '.join(bt) if bt else ''),pop,h]);total+=1
    j=json.dumps(out,ensure_ascii=False,separators=(',',':')).encode();md=hashlib.md5(j).digest()
    if md not in seen:
        z=zlib.compressobj(9,zlib.DEFLATED,-15);z=z.compress(j)+z.flush();seen[md]=(off,len(z),len(j));off+=len(z);chunks.append(z)
    idx[cd].append([rev,re.sub(r' \((En|Rev|NDSi).*','',b),*seen[md]])
I=json.dumps(idx,ensure_ascii=False,separators=(',',':')).encode();z=zlib.compressobj(9,zlib.DEFLATED,-15);Z=z.compress(I)+z.flush()
open('App/Resources/cheats-ds.bin','wb').write(struct.pack('<II',len(Z),len(I))+Z+b''.join(chunks))
print(len(games),'games',len(idx),'game codes',total,'cheats,',held,'need a button,',bad,'unreadable;',os.path.getsize('App/Resources/cheats-ds.bin')//1024,'KB')
