; Hello: a short one, for the SG-1000. Its video chip's Texas Instruments'
; TMS9918, as in a good many computers: in its second mode, where every line
; of every character has two colours of its own, and the picture's in thirds.
; The directions blow the balloons about.

.system sg1000
.title "Hello"

.define VDP     $BE
.define CTRL    $BF
.define PSG     $7F
.define WRITE   $4000
.define PATTERNS $0000          ; how the video memory's laid out
.define COLOURS $2000
.define NAMES   $3800
.define SPRITES $3B00
.define SHAPES  $1800
.define MANY    6

.ramsection "Memory" slot 3
Tick            db              ; it only has 1K
Wind            db
X               dsb MANY
Y               dsb MANY
.ends

.bank 0 slot 0
.org $0000
        di
        im 1
        jp Begin
.org $0038
        push af
        in a, (CTRL)            ; which says it's been noticed
        ld a, (Tick)
        inc a
        ld (Tick), a
        pop af
        ei
        ret
.org $0066
        retn

; A is what goes in the video chip's register B.
Register:
        out (CTRL), a
        ld a, b
        or $80
        out (CTRL), a
        ret
; HL's where in the video memory to go on from.
Address:
        ld a, l
        out (CTRL), a
        ld a, h
        or WRITE >> 8
        out (CTRL), a
        ret

Begin:
        ld sp, $C3F0
        ld hl, Registers
        ld b, 0
-:      ld a, (hl)
        call Register
        inc hl
        inc b
        ld a, b
        cp 8
        jr nz, -
        ld hl, 0                ; nothing anywhere
        call Address
        ld de, $4000
-:      xor a
        out (VDP), a
        dec de
        ld a, d
        or e
        jr nz, -
        ; The letters, in each third: they have two colours in the font, and here only the first.
        ld hl, PATTERNS
        call Letters
        ld hl, PATTERNS + $800
        call Letters
        ld hl, PATTERNS + $1000
        call Letters
        ; Their colours go down through a rainbow, a line at a time.
        ld hl, COLOURS
        call Address
        ld b, 3
--:     push bc
        ld bc, $800
-:      ld a, c
        and 7
        ld hl, Rainbow
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld a, (hl)
        out (VDP), a
        dec bc
        ld a, b
        or c
        jr nz, -
        pop bc
        djnz --
        ld de, Words
        ld b, 4
-:      push bc
        ld a, (de)
        ld l, a
        inc de
        ld a, (de)
        ld h, a
        inc de
        call Address
        call Say
        pop bc
        djnz -
        ld hl, SHAPES
        call Address
        ld hl, Balloon
        ld bc, 32 << 8 | VDP
-:      outi
        nop
        nop
        jr nz, -
        ld hl, Places
        ld de, X
        ld bc, MANY * 2
        ldir
        ld a, $E2               ; 16 x 16 sprites, the picture on, and it interrupts at the end of each
        ld b, 1
        call Register
        in a, (CTRL)
        ei

Main:
        ld hl, Tick
        ld a, (hl)
-:      halt
        cp (hl)
        jr z, -
        ; Where they've got to goes first, while the chip's not drawing.
        ld hl, SPRITES
        call Address
        ld c, 0
-:      ld b, 0
        ld hl, Y
        add hl, bc
        ld a, (hl)
        out (VDP), a
        ld hl, X
        add hl, bc
        nop
        ld a, (hl)
        out (VDP), a
        ld hl, Paint
        add hl, bc
        xor a
        out (VDP), a
        nop
        nop
        ld a, (hl)
        out (VDP), a
        inc c
        ld a, c
        cp MANY
        jr nz, -
        ld a, $D0               ; there are no more
        out (VDP), a
        call Drift
        call Hum
        jr Main

; Up they go, and with the wind.
Drift:
        in a, ($DC)
        cpl
        ld d, a
        ld c, 0
-:      ld b, 0
        ld hl, Y
        add hl, bc
        ld a, (Tick)
        add a, c
        and 1
        jr z, +
        dec (hl)
+:      ld a, (Tick)
        and 3
        jr nz, +
        bit 0, d
        jr z, +
        dec (hl)
+:      bit 1, d
        jr z, +
        inc (hl)
+:      ld a, (hl)              ; (off the top and in at the bottom, and never the 208 that ends them)
        cp 208
        jr nz, +
        ld (hl), 200
+:      ld hl, X
        add hl, bc
        ld a, (Tick)
        rrca
        rrca
        rrca
        rrca
        add a, c
        and 7
        push hl
        ld hl, _sway
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld a, (Tick)
        and 7
        ld a, (hl)
        pop hl
        jr nz, +
        add a, (hl)
        ld (hl), a
+:      bit 2, d
        jr z, +
        dec (hl)
+:      bit 3, d
        jr z, +
        inc (hl)
+:      inc c
        ld a, c
        cp MANY
        jr nz, -
        ret
_sway:  .db 1, 1, 0, 0, -1, -1, 0, 0

; A chord, a note at a time, over and over.
Hum:
        ld a, (Tick)
        and 7
        ret nz
        ld a, (Tick)
        rrca
        rrca
        rrca
        and 31
        ld e, a
        and 3
        ld c, a                 ; it gets quieter
        ld a, e
        srl a
        srl a
        add a, a
        ld hl, _notes
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld a, (hl)
        out (PSG), a
        inc hl
        ld a, (hl)
        out (PSG), a
        ld a, c
        add a, a
        add a, $92
        out (PSG), a
        ret
.macro Note args period
        .db $80 | (period & 15), period >> 4
.endm
_notes:
        Note 428
        Note 339
        Note 285
        Note 214
        Note 254
        Note 320
        Note 285
        Note 381

; Says what's at DE, up to a 0.
Say:
        ld a, (de)
        inc de
        or a
        ret z
        sub ' '
        out (VDP), a
        jr Say

; The font's four bytes to a line, and the first of them is all that's wanted.
Letters:
        call Address
        ld hl, Font
        ld de, 59 * 8
-:      ld a, (hl)
        out (VDP), a
        inc hl
        inc hl
        inc hl
        inc hl
        dec de
        ld a, d
        or e
        jr nz, -
        ret

Registers:
        .db $02, $82, NAMES >> 10, $FF, PATTERNS >> 11 | 3, SPRITES >> 7, SHAPES >> 11, $04
Rainbow:                       ; (it's counted backwards)
        .db $F0, $70, $50, $D0, $90, $80, $A0, $B0
Words:
        .dw NAMES + 5 * 32 + 8
        .db "HELLO, SG-1000!", 0
        .dw NAMES + 10 * 32 + 3
        .db "BORN IN 1983, THE SAME DAY", 0
        .dw NAMES + 12 * 32 + 3
        .db "AS THE FAMICOM: 15 JULY.", 0
        .dw NAMES + 20 * 32 + 5
        .db "BLOW THE BALLOONS ABOUT", 0
Places:
        .db 16, 64, 104, 150, 192, 224
        .db 180, 60, 130, 20, 160, 90
Paint: .db $08, $0A, $07, $0D, $02, $0F
Balloon:
        .dots "......##"
        .dots "....####"
        .dots "....#..#"
        .dots "...##..#"
        .dots "...##..#"
        .dots "...#####"
        .dots "...#####"
        .dots "...#####"
        .dots "....####"
        .dots "....####"
        .dots "......##"
        .dots ".......#"
        .dots "........"
        .dots ".......#"
        .dots "........"
        .dots ".......#"
        .dots "##......"
        .dots "####...."
        .dots "####...."
        .dots "#####..."
        .dots "#####..."
        .dots "#####..."
        .dots "#####..."
        .dots "#####..."
        .dots "####...."
        .dots "####...."
        .dots "##......"
        .dots "#......."
        .dots "#......."
        .dots "........"
        .dots "#......."
        .dots "........"

.include "lib/font.inc"
