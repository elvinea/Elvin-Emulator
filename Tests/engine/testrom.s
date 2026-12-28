@ A tiny original GBA program used only to test the engine.
.arm
.global _start
_start: b main
.fill 156,1,0
.ascii "EMU TESTROM "
.ascii "TEST"
.ascii "00"
.byte 0x96,0,0,0,0,0,0,0,0,0,0,0
.byte 0,0
.fill 4,1,0
.ascii "SRAM_V113"
.align 2
main:
 mov r0,#0x04000000
 ldr r1,=0x0403
 strh r1,[r0]
 @ picture: red gradient across
 mov r2,#0x06000000
 mov r3,#160
1: mov r4,#0
2: lsr r5,r4,#3
 strh r5,[r2],#2
 add r4,r4,#1
 cmp r4,#240
 bne 2b
 subs r3,r3,#1
 bne 1b
 @ sound: channel 2 square wave
 mov r1,#0x80
 strh r1,[r0,#0x84]
 ldr r1,=0xFF77
 strh r1,[r0,#0x80]
 mov r1,#2
 strh r1,[r0,#0x82]
 ldr r1,=0xF080
 strh r1,[r0,#0x68]
 ldr r1,=0x8700
 strh r1,[r0,#0x6C]
 mov r6,#0
loop:
3: ldrh r1,[r0,#6]
 cmp r1,#160
 bne 3b
4: ldrh r1,[r0,#6]
 cmp r1,#161
 bne 4b
 add r6,r6,#1
 ldr r2,=0x02000000
 str r6,[r2]           @ frame counter
 ldr r1,=0x04000130
 ldrh r1,[r1]
 mvn r1,r1
 strh r1,[r2,#4]       @ keys held
 ldr r3,=getmoney+1
 mov lr,pc
 bx r3
 ldr r2,=0x02000000
 str r0,[r2,#8]        @ "money"
 mov r3,#0x0E000000
 strb r6,[r3]          @ battery save
 mov r0,#0x04000000
 b loop
.pool
.align 2
.thumb
getmoney: mov r0,#42
 bx lr
 nop
 nop
