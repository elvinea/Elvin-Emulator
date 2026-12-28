import re,json,os,html
S='/home/claude/src/'
def sym(f):
    d={}
    for l in open(S+f):
        p=l.split()
        if len(p)==4 and re.fullmatch('[0-9a-f]{8}',p[0]): d.setdefault(p[3],int(p[0],16))
    return d
def gsym(f):
    d={}
    for l in open(S+f):
        m=re.match(r'[0-9a-f]{2}:([0-9a-f]{4}) (\w+)$',l.strip())
        if m: d.setdefault(m[2],int(m[1],16))
    return d
def nice(n):
    sp={'POKE_BALL':'Poké Ball','POKE_DOLL':'Poké Doll','NIDORAN_F':'Nidoran♀','NIDORAN_M':'Nidoran♂','MR_MIME':'Mr. Mime','HO_OH':'Ho-Oh','FARFETCHD':"Farfetch'd",'PP_UP':'PP Up','HP_UP':'HP Up','PP_MAX':'PP Max','PARLYZ_HEAL':'Paralyze Heal','KINGS_ROCK':"King's Rock",'EXP_SHARE':'Exp. Share','EXP_ALL':'Exp. All','SS_TICKET':'S.S. Ticket','S_S_TICKET':'S.S. Ticket','X_SPECIAL':'X Special'}
    if n in sp: return sp[n]
    return ' '.join(w if re.match(r'(TM|HM)\d',w) or w in('PP','HP','X','S','SS','ID') else w.capitalize() for w in n.split('_'))
def g3items(g):
    txt=open(S+f'poke{g}/include/constants/items.h').read(); d={}
    if 'enum' in txt[:400]:
        n=0
        for m in re.finditer(r'^\s+ITEM_(\w+)\s*(=\s*(\w+))?,',re.search(r'enum\s*(?:\w+\s*)?\{(.*?)\};',txt,re.S)[1],re.M):
            if m[3]: n=int(m[3],0) if re.match(r'\d',m[3]) else n
            d[m[1]]=n;n+=1
    for m in re.finditer(r'^#define ITEM_(\w+)\s+(0x[0-9A-Fa-f]+|\d+)\b',txt,re.M): d[m[1]]=int(m[2],0)
    return d
tms={v:k for k,v in g3items('ruby').items() if re.match(r'(TM|HM)\d\d_',k)}
def items3(g):
    out={}
    for k,v in g3items(g).items():
        if v==0 or v>400 or re.match(r'(0|UNUSED|[0-9A-F]{2,3}$|FIELD_ARROW|LIST_END|E_READER)',k): continue
        out[v]=nice(tms.get(v,k))
    return [[v,out[v]] for v in sorted(out)]
def species3(g):
    out=[]
    for m in re.finditer(r'^#define SPECIES_(\w+)\s+(\d+)\b',open(S+f'poke{g}/include/constants/species.h').read(),re.M):
        n=int(m[2])
        if 0<n<412 and not m[1].startswith('OLD_UNOWN') and not(g=='firered' and n==201) and n not in [x[0] for x in out]: out.append([n,nice(m[1])])
    return out
def asmconst(path,item):
    n=0;out=[];skip=0;tm=hm=0
    for l in open(S+path):
        l=l.split(';')[0].strip()
        if l.startswith('MACRO'): skip=1
        if l.startswith('ENDM'): skip=0;continue
        if skip: continue
        if re.match(r'const_def\b',l):
            a=l.split(); 
            if out: break
            n=int(a[1].replace('$','0x'),0) if len(a)>1 else 0
        elif l.startswith('const_skip'): n+=int((l.split()+['1'])[1].replace('$','0x'),0)
        elif l.startswith('const_next'): n=int(l.split()[1].replace('$','0x'),0)
        elif m:=re.match(r'const (\w+)',l): out.append([n,m[1]]);n+=1
        elif m:=re.match(r'add_(tm|hm) (\w+)',l):
            if m[1]=='tm': tm+=1; k='TM%02d'%tm
            else: hm+=1;k='HM%02d'%hm
            out.append([n,k+'_'+m[2]]);n+=1
    bad=r'(NO_|ITEM_[0-9A-F]|.*BADGE$|FLOOR|SURFBOARD|SAFARI_|POKEDEX|MISSINGNO|UNUSED|EGG$|FOSSIL_|MON_GHOST|.*_CANCEL|TERU)'
    return [[a,nice(b)] for a,b in out if a and a<=255 and not re.match(bad,b)]
C=lambda n,c,l,d='',t='':dict(n=n,c=c,l=l,d=d,t=t)
OFF={'emerald':dict(flags=4720,vars=5020,pc=1176,seen=[2440,15140],rv=0x21),'firered':dict(flags=3808,vars=4096,pc=664,seen=[1528,14872],rv=0x20),'ruby':dict(flags=4640,vars=4928,pc=1176,seen=[2360,14988],rv=0x21)}
def g3(fam,f):
    s=sym(f);o=OFF[fam];R=[]
    rom=lambda fn,*h,off=0:[f'{s[fn]+off+2*i:08X}:{x:04X}' for i,x in enumerate(h)]
    ram=lambda a,v,w=4:f'{a:08X}:{v:0{w}X}'
    ptr=fam!='ruby'
    def sb(b,off,v,w=16):
        if not ptr: return ram((0x02025734 if b==1 else 0x02024EA4)+off,v,w//4)
        p=s[f'gSaveBlock{b}Ptr']; q=((p>>4)&0xF00000)|(p&0xFFFFF)
        assert off%2==0 or w==8
        return f'{(0x42000000 if w==16 else 0x40000000)|q:08X} {((off//2)<<16|v) if w==16 else (off<<8|v):08X}'
    T='PARv3 raw' if ptr else ''
    # money
    if ptr:
        R.append(C('Money always 999,999','Money',rom('GetMoney',0x4800,0x4770,0x423F,0x000F),'Shops never drain it. Buy or sell something while it is on to keep the money after you switch it off.'))
        R.append(C('Coins always 9,999','Money',rom('GetCoins',0x4800,0x4770,0x270F,0),'Game Corner. You still need the Coin Case.'))
        assert s['GetMoney']%4==0 and s['GetCoins']%4==0
    else:
        R.append(C('Money always 999,999','Money',[ram(0x02025734+1168,999999,8)])); R.append(C('Coins always 9,999','Money',[ram(0x02025734+1172,9999)],'You still need the Coin Case.'))
    R.append(C('Everything is free','Money',rom('RemoveMoney',0x4770)+rom('IsEnoughMoney',0x2001,0x4770),'Buy anything with any balance. Nothing is deducted.'))
    if fam=='emerald': R.append(C('9,999 Battle Points','Money',[sb(2,3768,9999)],'Battle Frontier.',T))
    R.append(C('Items never run out','Items',rom('RemoveBagItem',0x2001,0x4770),'Balls, potions, TMs and Rare Candies are never used up. Switch it off for story hand-ins.'))
    R.append(C('Infinite Repel','World',[sb(1,o['vars']+2*o['rv'],250)],'Permanent Repel: blocks wild Pokémon below your lead\'s level.',T))
    # battle
    bm=s['gBattleMons'];cb=s['Cmd_handleballthrow' if ptr else 'atkEF_handleballthrow']+(0x28A if fam=='firered' else 0x266)
    R.append(C('Every ball catches (100%)','Battle',[f'{cb:08X}:46C0'],'Wild Pokémon only. Trainers\' Pokémon stay blocked.'))
    R.append(C('One-hit KO','Battle',[ram(bm+i*0x58+o2,v) for i in range(4) for o2,v in ((2,999),(8,999)) if i%2==0]+[ram(bm+i*0x58+o2,1) for i in (1,3) for o2 in (4,10)],'Your Attack at 999 against Defence of 1, singles and doubles. Immunities still apply.'))
    R.append(C('Your HP stays at 999 in battle','Battle',[ram(bm+40,999),ram(bm+44,999)],'First battler only. HP looks odd afterwards until you heal.'))
    R.append(C('Infinite PP','Battle',[ram(bm+36,0x6363),ram(bm+38,0x6363)],'First battler, all four moves.'))
    R.append(C('Never poisoned, asleep or paralysed','Battle',[ram(bm+76,0,8)],'First battler.'))
    R.append(C('Your stats maxed (+6 all stages)','Battle',[ram(bm+24,0x0C0C)+'' if 0 else ram(bm+25,0x0C,2)]+[ram(bm+26+2*i,0x0C0C) for i in range(3)],'Attack, Defence, Speed, Specials, accuracy and evasion.'))
    R.append(C('Opponent\'s stats floored (-6)','Battle',[ram(bm+0x58+25,0,2)]+[ram(bm+0x58+26+2*i,0) for i in range(3)],'Single battles.'))
    pp=s['gPlayerParty']
    for i,n in enumerate(['1st','2nd','3rd','4th','5th','6th']): R.append(C(f'{n} Pokémon: all stats 999','Party',[ram(pp+100*i+86+2*k,999) for k in range(7)],'Lasts until it levels up or you use a PC box.'))
    # world
    R.append(C('Walk through walls','World',rom('CheckForPlayerAvatarCollision',0x2000,0x4770)+rom('GetBikeCollision' if ptr else 'get_some_collision',0x2000,0x4770),'On foot and on the bike. Switch it off for ledges, boulders and getting off Surf.'))
    R.append(C('No wild encounters','World',rom('StandardWildEncounter',0x2000,0x4770),'Fishing and scripted battles still work.'))
    R.append(C('Trainers never spot you','World',rom('CheckForTrainersWantingBattle' if ptr else 'CheckTrainers',0x2000,0x4770),'Talk to a trainer to battle them.'))
    R.append(C('Run indoors','World',rom('IsRunningDisallowed',0x2000,0x4770),'You need the Running Shoes.'))
    R.append(C('Ride the bike anywhere','World',rom('Overworld_IsBikingAllowed',0x2001,0x4770)))
    R.append(C('Everything looks shiny','World',rom('IsShinyOtIdPersonality',0x2001,0x4770),'Visual only: Pokémon go back to normal when it is off.'))
    R.append(C('Infinite Safari Balls and steps','World',[ram(s['gNumSafariBalls'],30,2),ram(s.get('sSafariZoneStepCounter',s.get('gSafariZoneStepCounter')),500)]))
    P='Permanent once you save.'
    if fam=='firered':
        R.append(C('All 8 badges','Unlocks',[sb(1,o['flags']+0x104,0xFF,8)],P+' Can skip story gates, so keep a spare save.',T))
        R.append(C('Fly anywhere','Unlocks',[sb(1,o['flags']+0x112,0xFFFF),sb(1,o['flags']+0x114,0x0F,8)],P,T))
    else:
        b=0x10D if fam=='emerald' else 0x101
        R.append(C('Badges 2 to 8','Unlocks',[sb(1,o['flags']+b,0xFF,8)],P+' Win the first badge normally. Can skip story gates, so keep a spare save.',T))
        R.append(C('Fly anywhere','Unlocks',[sb(1,o['flags']+b+1,0xFF,8),sb(1,o['flags']+b+2,0x7F,8)],P,T))
    dex=[]
    for bl,of in [(2,24+16),(2,24+68)]+[(1,x) for x in o['seen']]:
        dex+=[sb(bl,of+2*i,0xFFFF) for i in range(24)]+[sb(bl,of+48,3,8)]
    R.append(C('Complete Pokédex','Unlocks',dex,P+' Marks everything seen and caught.',T))
    wf,wr,lo=dict(emerald=('CreateWildMon',(6,7),(4,0xA)),firered=('GenerateWildMon',(4,6),(4,0xA)),ruby=('CreateWildMon',(4,5),(8,0xE)))[fam]
    wild=dict(k='g3',a=s[wf],r=wr,o=lo)
    if ptr:
        p=s['gSaveBlock1Ptr']; item=dict(k='ptr',p=(0x42000000|((p>>4)&0xF00000)|(p&0xFFFFF)),o=o['pc'],max=50,t='PARv3 raw')
    else: item=dict(k='abs',o=0x02025734+o['pc'],max=50,t='')
    return R,wild,item
def gb(fam,f):
    s=gsym(f);R=[]
    w=lambda a,*v:[f'01{x:02X}{(a+i)&255:02X}{(a+i)>>8:02X}' for i,x in enumerate(v)]
    g1=fam in('red','yellow'); P='Permanent once you save.'
    if g1:
        R.append(C('Money always 999,999','Money',w(s['wPlayerMoney'],0x99,0x99,0x99))); R.append(C('Coins always 9,999','Money',w(s['wPlayerCoins'],0x99,0x99),'You still need the Coin Case.'))
        R.append(C('Max catch rate','Battle',w(s['wEnemyMonActualCatchRate'],255),'Weaken the target a little and almost any ball works.'))
        R.append(C('Infinite PP','Battle',w(s['wBattleMonPP'],*[0x28]*4),'40 PP for all four moves.'))
        R.append(C('No wild encounters','World',w(s['wNumberOfNoRandomBattleStepsLeft'],3)))
        R.append(C('Infinite Repel','World',w(s['wRepelRemainingSteps'],250),'Blocks wild Pokémon below your lead\'s level.'))
        R.append(C('Walk through walls','World',w(s['wSimulatedJoypadStatesIndex'],1),'Glitchy by nature. Switch it off before cutscenes, doors and boats.'))
        R.append(C('Infinite Safari Balls and steps','World',w(s['wNumSafariBalls'],30)+w(s['wSafariSteps'],1,0xF6)))
        R.append(C('All 8 badges','Unlocks',w(s['wObtainedBadges'],255),P+' Can skip story gates, so keep a spare save.'))
        R.append(C('Fly anywhere','Unlocks',w(s['wTownVisitedFlag'],255,7),P))
        R.append(C('Complete Pokédex','Unlocks',w(s['wPokedexOwned'],*[255]*18,0x7F)+w(s['wPokedexSeen'],*[255]*18,0x7F),P))
        if fam=='yellow': R.append(C('Pikachu loves you','Party',w(s['wPikachuHappiness'],255)))
        wild=dict(k='g1',a=s['wCurOpponent'],l=s['wCurEnemyLevel']); it=dict(k='gb',o=s['wBagItems'],max=20,t='')
    else:
        R.append(C('Money always 999,999','Money',w(s['wMoney'],0x0F,0x42,0x3F))); R.append(C('Coins always 9,999','Money',w(s['wCoins'],0x27,0x0F),'You still need the Coin Case.'))
        R.append(C('Max catch rate','Battle',w(s['wEnemyMonCatchRate'],255),'Weaken the target a little and almost any ball works.'))
        R.append(C('Infinite PP','Battle',w(s['wBattleMonPP'],*[0x28]*4),'40 PP for all four moves.'))
        R.append(C('Wild Pokémon are shiny','Battle',w(s['wEnemyMonDVs'],0xEA,0xAA),'Real shinies that stay shiny once caught. Switch it off for trainer battles.'))
        R.append(C('No wild encounters','World',w(s['wWildEncounterCooldown'],255)))
        R.append(C('Infinite Repel','World',w(s['wRepelEffect'],250),'Blocks wild Pokémon below your lead\'s level.'))
        R.append(C('Walk through walls','World',w(s['wTileDown'],0,0,0,0)+w(s['wTilePermissions'],0),'Switch it off for doors, ledges and Surf.'))
        R.append(C('Infinite Park Balls','World',w(s['wParkBallsRemaining'],20),'Bug-Catching Contest.'))
        R.append(C('Lead Pokémon at max happiness','Party',w(s['wPartyMon1Happiness'],255),'Quick Crobat, Espeon and Umbreon.'))
        R.append(C('99 of every TM and HM','Items',w(s['wTMsHMs'],*[99]*57),P))
        R.append(C('All 16 badges','Unlocks',w(s['wJohtoBadges'],255,255),P+' Can skip story gates, so keep a spare save.'))
        R.append(C('Fly anywhere','Unlocks',w(s['wVisitedSpawns'],255,255,255,0x0F),P))
        R.append(C('Complete Pokédex','Unlocks',w(s['wPokedexCaught'],*[255]*31,7)+w(s['wPokedexSeen'],*[255]*31,7),P))
        wild=dict(k='g2',a=s['wTempWildMonSpecies']); it=dict(k='gb',o=s['wItems'],max=20,t='')
    R.append(C('One-hit KO','Battle',w(s['wBattleMonAttack'],0,255)+w(s['wBattleMonSpecial' if g1 else 'wBattleMonSpclAtk'],0,255)+w(s['wEnemyMonDefense'],0,1)+w(s['wEnemyMonSpecial' if g1 else 'wEnemyMonSpclDef'],0,1),'Your Attack maxed against Defence of 1. Immunities still apply.'))
    R.append(C('Your HP stays at 999 in battle','Battle',w(s['wBattleMonHP'],3,0xE7)+w(s['wBattleMonMaxHP'],3,0xE7),'HP looks odd afterwards until you heal.'))
    R.append(C('Never poisoned, asleep or paralysed','Battle',w(s['wBattleMonStatus'],0)))
    return R,wild,it
# community database
B=S+'db/cht/Nintendo - Game Boy'
def lines(code,plat):
    code=code.strip()
    if '?' in code or not code: return None
    if plat=='gba':
        t=[x for x in re.split(r'[+\s]+',code) if x];out=[];i=0
        while i<len(t):
            if len(t[i])==12: out.append(t[i][:8]+' '+t[i][8:]);i+=1;continue
            if i+1<len(t) and len(t[i])==8 and len(t[i+1]) in(4,8): out.append(t[i]+' '+t[i+1]);i+=2;continue
            return None
        return out if all(re.fullmatch('[0-9A-Fa-f ]+',x) for x in out) and len({len(x) for x in out})==1 else None
    out=[x for x in code.split('+') if x]
    return out if all(re.fullmatch(r'[0-9A-Fa-f]{8}|[0-9A-Fa-f]{3}-[0-9A-Fa-f]{3}(-[0-9A-Fa-f]{3})?',x) for x in out) else None
CORE=r'money|cash|coins|infinite pp|max(imum)? stat|1[- ]hit|complete pok|seen all|all badges|free day|hp|no random|infinite time \[saf|safari|walk through|encounter ?less|all misc|all pok|key items|have all tm|all tm|running shoes|fly to|park ball|repel|protect status|no status|kill|decoration'
MAST=r'master code|must be on|anti dma|enable code|enabler'
WEIRD=r'glitch|erase|weird|sounds|^echo|only codes|invisible|cost 49|different|gg button|first item|second item|type of|fourth ability|starter pokeball|change opponent|number of|direction|options? |default move|pokémon attacking|move selected|start the game with any|mobile|item bought|unheard|phone|happiness|timer$|health meter|main menu|catch any|find wild|people|skip trainer|100%|infinite health|sudden death|in-game|shiny|modest|ticket|sea map|fly |strength on|to pokemon screen|infinite items|infinite berries|infinite pc|infinite tm|cost 1\$|skip intro|trainers eyes'
JUNK=r'modif|\bmod\b|slot|position|name|rival|music|infinite quantity|editor|hero is|person who|before battle|pacific|picture|pic$|debug|instant (fe)?male|master ball purchase|start with|\?|day of week|hatching|max (speed|att|def|spec|exp|hp)|\[larger|\[smaller|^level |badge$'
def comm(path,plat,core=True,ramonly=False,only=None):
    txt=open(B+path,encoding='utf8',errors='replace').read(); d=dict(re.findall(r'cheat(\d+)_desc = "(.*)"',txt));c=dict(re.findall(r'cheat(\d+)_code = "(.*)"',txt));out=[];seen=set()
    for k in d:
        n=html.unescape(d[k]);n=re.sub(r'PokÃ.*?mon','Pokémon',n);n=re.sub(r'PokÃ.*?ball','Pokéball',n);n=re.sub(r'\bPKMN\b','Pokémon',n).strip().replace('Fre Daycare','Free Daycare').replace('Alway ','Always ').replace('Resistence','Resistance').replace('Birchs','Birch\'s');n=re.sub('Pokemon','Pokémon',n)
        if core and re.search(CORE+'|'+WEIRD,n,re.I) or re.search(MAST,n,re.I) or re.search(JUNK,n,re.I) or '�' in n or 'Ã' in n: continue
        l=lines(c.get(k,''),plat)
        if not l or n.lower() in seen: continue
        if ramonly and any(not re.match(r'[3478][23]',x) and not re.match(r'0000000\d 0002',x) for x in l): continue
        seen.add(n.lower()); out.append(C(n[:80],'Community',l,'' ))
        if len(out)>=60: break
    return out
A=' Advance/Pokemon - ';G=' Color/Pokemon'
c_em=comm(A+'Emerald Version (USA, Europe) (Code Breaker).cht','gba');fr=A+'FireRed Version (USA, Europe) (Rev 1).cht';lg=A+'Leaf Green Version (V1.1)(USA)(Code Breaker).cht'
c_ru=comm(A+'Ruby Version (Code Breaker)(USA).cht','gba');c_sa=comm(A+'Sapphire Version (USA)(Code Breaker).cht','gba')
c_red=comm('/Pokemon - Red Version (USA, Europe) (SGB Enhanced).cht','gb');c_y=comm('/Pokemon - Yellow Version - Special Pikachu Edition (USA, Europe) (GBC,SGB Enhanced).cht','gb')
c_g=comm(G+' - Gold Version (USA, Europe) (SGB Enhanced) (GB Compatible).cht','gb');c_s=comm(G+' - Silver Version (USA, Europe) (SGB Enhanced) (GB Compatible).cht','gb')
c_c=comm(G+' - Crystal Version (USA, Europe).cht','gb')
def dirs(x): # normalise uppercase
    for c in x: c['l']=[l.upper() for l in c['l']]
    return x
games=[];lists={}
lists['i_em']=items3('emerald');lists['i_fr']=items3('firered');lists['i_rs']=items3('ruby')
lists['s_em']=species3('emerald');lists['s_fr']=species3('firered');lists['s_rs']=species3('ruby')
for a,b in [('red','red'),('yellow','yellow'),('gold','gold'),('crystal','crystal')]:
    lists['i_'+a]=asmconst(f'poke{b}/constants/item_constants.asm',1);lists['s_'+a]=asmconst(f'poke{b}/constants/pokemon_constants.asm',0)
def add(id,n,sys,hdr,sha,res=None,il='',sl='',co=[]):
    R,w,i=res if res else ([],None,None)
    games.append(dict(id=id,n=n,s=sys,h=hdr,sha=sha,c=R+dirs(json.loads(json.dumps(co))),w=w,i=i,il=il,sl=sl))
add('em','Emerald (US/EU)','GBA','BPEE0','f3ae088181bf583e55daf962a92bb46f4f1d07b7',g3('emerald','sym-pokeemerald/pokeemerald.sym'),'i_em','s_em',c_em)
for id,n,h,sh,f,co in [('fr0','FireRed (US/EU v1.0)','BPRE0','41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc','pokefirered',comm(fr,'gba',ramonly=True)),('fr1','FireRed (US/EU v1.1)','BPRE1','dd5945db9b930750cb39d00c84da8571feebf417','pokefirered_rev1',comm(fr,'gba')),('lg0','LeafGreen (US/EU v1.0)','BPGE0','574fa542ffebb14be69902d1d36f1ec0a4afd71e','pokeleafgreen',comm(lg,'gba',ramonly=True)),('lg1','LeafGreen (US/EU v1.1)','BPGE1','7862c67bdecbe21d1d69ce082ce34327e1c6ed5e','pokeleafgreen_rev1',comm(lg,'gba'))]:
    if id in('fr0','lg0'): co=[c for c in co if not any(re.match(r'[3478]3',x) for x in c['l'])]
    add(id,n,'GBA',h,sh,g3('firered',f'sym-pokefirered/{f}.sym'),'i_fr','s_fr',co)
sh=dict(pokeruby='f28b6ffc97847e94a6c21a63cacf633ee5c8df1e',pokeruby_rev1='610b96a9c9a7d03d2bafb655e7560ccff1a6d894',pokeruby_rev2='5b64eacf892920518db4ec664e62a086dd5f5bc8',pokesapphire='3ccbbd45f8553c36463f13b938e833f652b793e4',pokesapphire_rev1='4722efb8cd45772ca32555b98fd3b9719f8e60a9',pokesapphire_rev2='89b45fb172e6b55d51fc0e61989775187f6fe63c')
for v,code,co in (('ruby','AXVE',c_ru),('sapphire','AXPE',c_sa)):
    for r in (0,1,2):
        f=f'poke{v}'+(f'_rev{r}' if r else ''); add(v[0]+'u'*(v=='ruby')+'a'*(v!='ruby')+str(r),f'{v.capitalize()} (US/EU v1.{r})','GBA',f'{code}{r}',sh[f],g3('ruby',f'sym-pokeruby/{f}.sym'),'i_rs','s_rs',co)
add('red','Red (US/EU)','GB','POKEMON RED','ea9bcae617fdf159b045185467ae58b2e4a48b9a',gb('red','sym-pokered/pokered.sym'),'i_red','s_red',c_red)
add('blue','Blue (US/EU)','GB','POKEMON BLUE','d7037c83e1ae5b39bde3c30787637ba1d4c48ce2',gb('red','sym-pokered/pokeblue.sym'),'i_red','s_red',c_red)
add('yel','Yellow (US/EU)','GB','POKEMON YELLOW','cc7d03262ebfaf2f06772c1a480c7d9d5f4a38e1',gb('yellow','sym-pokeyellow/pokeyellow.sym'),'i_yellow','s_yellow',c_y)
add('gold','Gold (US/EU)','GBC','POKEMON_GLD','d8b8a3600a465308c9953dfa04f0081c05bdcb94',gb('gold','sym-pokegold/pokegold.sym'),'i_gold','s_gold',c_g)
add('silv','Silver (US/EU)','GBC','POKEMON_SLV','49b163f7e57702bc939d642a18f591de55d92dae',gb('gold','sym-pokegold/pokesilver.sym'),'i_gold','s_gold',c_s)
add('crys','Crystal (US/EU)','GBC','PM_CRYSTAL','f4cd194bdee0d04ca4eac29e09b8e4e9d818c133,f2f52230b536214ef7c9924f483392993e226cfb',gb('crystal','sym-pokecrystal/pokecrystal.sym'),'i_crystal','s_crystal',c_c)
add('unb','Unbound (ROM hack)','GBA','','',co=comm(' Advance/Pokemon Unbound','gba',core=False)) if os.path.isfile(B+' Advance/Pokemon Unbound') else None
import glob
def first(p): return glob.glob(glob.escape(B)+p)[0][len(B):]
add('pmd','Mystery Dungeon: Red Rescue Team','GBA','B24E','',co=comm(first(' Advance/Pokemon Mystery*'),'gba',core=False))
add('pinrs','Pinball: Ruby & Sapphire','GBA','BPPE','',co=comm(first(' Advance/Pokemon Pinball*'),'gba',core=False))
add('pin','Pinball (US)','GBC','POKEMONPINBALL','',co=comm(first(' Color/Pokemon Pinball (USA, Aus*'),'gb',core=False))
add('tcg','Trading Card Game (US)','GBC','POKECARD','',co=comm(first(' Color/Pokemon Trading Card Game (USA, Aus*'),'gb',core=False))
add('puz','Puzzle Challenge (US)','GBC','POKEMON PC','',co=comm(first(' Color/Pokemon Puzzle Challenge (USA, Aus*'),'gb',core=False))
# GB/GBC community codes without symbols: drop raw zero placeholders
json.dump(dict(games=games,lists=lists),open('/home/claude/tool/data.json','w'),ensure_ascii=False,separators=(',',':'))
for g in games: print(g['id'],g['n'],'core',sum(c['c']!='Community' for c in g['c']),'comm',sum(c['c']=='Community' for c in g['c']),'items',len(lists.get(g['il'],[])),'species',len(lists.get(g['sl'],[])))
for k,v in lists.items(): print(k,len(v),v[:4],v[-3:])
for g in games:
    if g['id'] in('em','fr1','lg1','ru0','red','gold','crys','unb','pin','tcg','puz','pmd'): print(g['id'],[c['n'] for c in g['c'] if c['c']=='Community'])
