"""Builds link.gba and link.gb. Needs clang and arm-none-eabi binutils."""
import os,subprocess as s,tempfile
h=os.path.dirname(os.path.abspath(__file__));t=tempfile.mkdtemp()
s.check_call(['clang','--target=armv4t-none-eabi','-mcpu=arm7tdmi','-marm','-mfloat-abi=soft','-Os','-ffreestanding','-fno-builtin','-w','-c',f'{h}/link.c','-o',f'{t}/l.o'])
open(f'{t}/l','w').write('SECTIONS { . = 0x08000000; .text : {*(.start) *(.text*) *(.rodata*)} /DISCARD/ : {*(.ARM*) *(.comment)}}')
s.check_call(['arm-none-eabi-ld','-T',f'{t}/l',f'{t}/l.o','-o',f'{t}/l.elf']);s.check_call(['arm-none-eabi-objcopy','-O','binary',f'{t}/l.elf',f'{t}/l.bin'])
r=open(f'{t}/l.bin','rb').read().ljust(32768,b'\xff');open(f'{h}/link.gba','wb').write(r)
# The Game Boy one: whoever holds START provides the clock. Each side sends a counter and checks the other's.
# WRAM: C000 ready, C001 next to send, C002 expected, C003 transfers, C004 mistakes, C005 am I the clock, C006 last byte, C007 first one done
c=[];lab={};fix=[]
def e(*b): c.extend(b)
def L(n): lab[n]=len(c)
def jr(op,n): e(op,0);fix.append((len(c)-1,n,1))
def ab(op,n): e(op,0,0);fix.append((len(c)-2,n,2))
base=0x150
e(0xF3,0x31,0xFE,0xDF, 0xAF, 0x21,0x00,0xC0, 0x06,0x10); L('z'); e(0x22,0x05); jr(0x20,'z')
e(0x3E,0x01,0xEA,0x01,0xC0, 0xE0,0x01)          # send 1 first
e(0x3E,0x20,0xE0,0x00); e(0x3E,0x10,0xE0,0x00)  # read the buttons row
e(0xF0,0x00,0xF0,0x00,0xE6,0x08); jr(0x20,'slave') # START up?
e(0x3E,1,0xEA,5,0xC0); jr(0x18,'go')
L('slave'); e(0x3E,0x80,0xE0,0x02)
L('go'); e(0x3E,0x08,0xE0,0xFF, 0xAF,0xE0,0x0F, 0xFB)
L('main'); e(0xFA,5,0xC0,0xA7); jr(0x28,'main')
e(0xFA,0x44,0xFF) ; e(0xFE,0x40); jr(0x20,'main')  # once a frame, on line 64 (LY)
e(0x3E,0x81,0xE0,0x02)
L('w'); e(0xFA,0x44,0xFF,0xFE,0x40); jr(0x28,'w'); jr(0x18,'main')
L('irq'); e(0xF5,0xC5)
e(0xF0,0x01,0x47,0xEA,6,0xC0)                   # b = what came in
e(0xFA,7,0xC0,0xA7); jr(0x28,'first')
e(0xFA,2,0xC0,0xB8); jr(0x28,'ok'); e(0xFA,4,0xC0,0x3C,0xEA,4,0xC0); L('ok')
L('first'); e(0x3E,1,0xEA,7,0xC0); e(0x78,0x3C,0xEA,2,0xC0)
e(0xFA,3,0xC0,0x3C,0xEA,3,0xC0)
e(0xFA,1,0xC0,0x3C,0xEA,1,0xC0,0xE0,0x01)
e(0xFA,5,0xC0,0xA7); jr(0x20,'m'); e(0x3E,0x80,0xE0,0x02); L('m'); e(0xC1,0xF1,0xD9)
for at,n,w in fix:
    d=lab[n]
    if w==1: v=d-(at+1); assert -128<=v<128; c[at]=v&255
    else: d+=base; c[at]=d&255; c[at+1]=d>>8
g=bytearray(32768); g[0x100:0x104]=bytes([0,0xC3,0x50,1])
logo='CEED6666CC0D000B03730083000C000D0008111F8889000EDCCC6EE6DDDDD999BBBB67636E0EECCCDDDC999FBBB9333E'
g[0x104:0x134]=bytes.fromhex(logo); g[0x134:0x13D]=b'LINK TEST'
i=lab['irq']+base; g[0x58:0x5B]=bytes([0xC3,i&255,i>>8]); g[base:base+len(c)]=bytes(c)
x=0
for b in g[0x134:0x14D]: x=(x-b-1)&255
g[0x14D]=x; open(f'{h}/link.gb','wb').write(g); print(len(r),len(c))
