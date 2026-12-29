"""Builds testrom.nds from arm9.c and arm7.c. Needs clang and arm-none-eabi binutils."""
import os,struct,subprocess as s,tempfile
h=os.path.dirname(os.path.abspath(__file__));t=tempfile.mkdtemp()
def cc(n,cpu,at):
    s.check_call(['clang','--target='+('armv5te' if cpu=='arm946e-s' else 'armv4t')+'-none-eabi','-mcpu='+cpu,'-marm','-mfloat-abi=soft','-Os','-ffreestanding','-fno-builtin','-w','-c',f'{h}/{n}.c','-o',f'{t}/{n}.o'])
    open(f'{t}/l','w').write('SECTIONS { . = %#x; .text : {*(.start) *(.text*) *(.rodata*) *(.data*) *(.bss*)} /DISCARD/ : {*(.ARM*) *(.comment)}}'%at)
    s.check_call(['arm-none-eabi-ld','-T',f'{t}/l',f'{t}/{n}.o','-o',f'{t}/{n}.elf']);s.check_call(['arm-none-eabi-objcopy','-O','binary',f'{t}/{n}.elf',f'{t}/{n}.bin']);return open(f'{t}/{n}.bin','rb').read()
a9=struct.pack('<II',0xE7FFDEFF,0xE7FFDEFF).ljust(0x800,b'\0')+cc('arm9','arm946e-s',0x02000800);a7=cc('arm7','arm7tdmi',0x02380000)
a9=a9.ljust((len(a9)+511)&~511,b'\0');off7=0x4000+len(a9);H=bytearray(0x4000)
H[0:12]=b'EMU TESTROM ';H[12:16]=b'TEST';H[16:18]=b'00';H[0x14]=0
struct.pack_into('<IIII',H,0x20,0x4000,0x02000800,0x02000000,len(a9));struct.pack_into('<IIII',H,0x30,off7,0x02380000,0x02380000,len(a7))
struct.pack_into('<II',H,0x80,off7+len(a7),0x4000);struct.pack_into('<H',H,0x15C,0xCF56)
rom=bytes(H)+a9+a7;rom=rom.ljust(32768,b'\xff');open(f'{h}/testrom.nds','wb').write(rom);print(len(rom))
