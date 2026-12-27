; What every one of these programs starts with: the console set up, and the
; odd jobs that all of them have. A program that includes this has a Begin,
; to go to when that's done, and an OnFrame, which is called at the end of
; each picture. It can have lines interrupt too: see SetLine.

.define VDP     $BE             ; the video chip's memory,
.define CTRL    $BF             ; and what it's told
.define VCOUNT  $7E
.define PSG     $7F
.define WRITE   $4000           ; add these to an address, to write there
.define REG     $8000           ; or a register's number (x 256) and its value
.define COLOURS $C000

.define UP      $01             ; how Held and Pressed have the buttons
.define DOWN    $02
.define LEFT    $04
.define RIGHT   $08
.define ONE     $10
.define TWO     $20
.define START   $80             ; the Game Gear's Start, or the Master System's Pause

.define NAMES   $3800           ; the video memory's plan: the picture,
.define SPRITES $3F00           ; and where the sprites are

.ramsection "Start" slot 3
Frames          db              ; how many there have been
Ready           db              ; not 0 when a picture's worth of work is done
Held            db              ; buttons that are down,
Pressed         db              ; and those that weren't last time
Paused          db              ; Pause was pressed: it interrupts
OnLine          dw              ; what to do when a line does
Seed            dw
SpriteCount     db
SpriteTurn      db              ; which goes first: it changes, so that where there are too many they flicker
SpriteY         dsb 64          ; what's to be put in the video memory: across, then which, for each
SpriteX         dsb 128
Text_           dsb 6
.ends

.bank 0 slot 0
.org $0000
        di
        im 1
        jp Setup

.org $0008                      ; rst $08: HL to the video chip, as an address or a register
        ld a, l
        out (CTRL), a
        ld a, h
        out (CTRL), a
        ret

.org $0018                      ; rst $18: a word to the video memory
        ld a, l
        out (VDP), a
        ld a, h
        nop
        out (VDP), a
        ret

.org $0038
        push af
        in a, (CTRL)            ; the top bit's whether the picture's over
        rlca
        jr c, Frame
        push hl
        ld hl, (OnLine)
        jp (hl)
LineDone:                       ; where OnLine goes when it's finished
        pop hl
        pop af
        ei
        ret

.org $0066
        push af
        ld a, 1
        ld (Paused), a
        pop af
        retn

Frame:
        push bc
        push de
        push hl
        push ix
        push iy
        ld hl, Frames
        inc (hl)
        call OnFrame
        pop iy
        pop ix
        pop hl
        pop de
        pop bc
        pop af
        ei
        ret

Setup:
        ld sp, $DFF0
        ld hl, $C000            ; memory's cleared,
        ld de, $C001
        ld bc, $1FEF
        ld (hl), 0
        ldir
        xor a                   ; the cartridge's banks put in order,
        ld ($FFFC), a
        ld ($FFFD), a
        inc a
        ld ($FFFE), a
        inc a
        ld ($FFFF), a
        ld a, $FF               ; both pads are for reading, everything's quiet,
        out ($3F), a
        call Quiet
        ld hl, _registers       ; the video chip told how things are,
        ld b, 11
        ld c, $80
-:      ld a, (hl)
        out (CTRL), a
        ld a, c
        out (CTRL), a
        inc hl
        inc c
        djnz -
        ld hl, WRITE            ; and its memory cleared
        rst $08
        ld bc, $4000
-:      xor a
        out (VDP), a
        dec bc
        ld a, b
        or c
        jr nz, -
        ld hl, $1DEA
        ld (Seed), hl
        ld hl, LineDone
        ld (OnLine), hl
        call HideSprites
        jp Begin
_registers:                     ; Sega's mode, 8 x 16 sprites with their own half of the memory, and the screen still off
        .db $06, $A2, $FF, $FF, $FF, $FF, $FF, $00, $00, $00, $FF

Quiet:
        ld a, $9F
        out (PSG), a
        ld a, $BF
        out (PSG), a
        ld a, $DF
        out (PSG), a
        ld a, $FF
        out (PSG), a
        ret

ScreenOn:
        ld hl, REG|$1E2
        rst $08
        ret
ScreenOff:
        ld hl, REG|$1A2
        rst $08
        ret

; Has HL called at every line after this many, and then as many again, from the top of each picture.
SetLine:
        ld (OnLine), hl
        ld l, a
        ld h, $8A
        rst $08
        ld hl, REG|$16
        rst $08
        ret
NoLine:
        ld hl, REG|$06
        rst $08
        ret

; Waits till the next picture's begun.
Wait:
        ld a, (Frames)
        ld b, a
-:      halt
        ld a, (Frames)
        cp b
        jr z, -
        ret

; BC bytes from HL to the video memory, wherever it's been told.
Copy:
        ld a, b
        ld b, c
        ld c, VDP
        inc b
        dec b
        jr z, +
        inc a
+:      ld d, a
-:      outi
        jr nz, -
        dec d
        jr nz, -
        ret

; A byte in A, BC times.
Fill:
        ld d, a
-:      ld a, d
        out (VDP), a
        dec bc
        ld a, b
        or c
        jr nz, -
        ret

; What the buttons are doing. The Master System's Pause and the Game Gear's Start are the same to us.
ReadPad:
        in a, ($DC)
        cpl
        and $3F
        ld c, a
.ifdef GAMEGEAR
        in a, ($00)
        cpl
        and START
        or c
        ld c, a
.endif
        ld hl, Held
        ld a, (hl)
        cpl
        and c
        ld (hl), c
        ld c, a
        ld a, (Paused)
        or a
        jr z, +
        xor a
        ld (Paused), a
        set 7, c
+:      ld a, c
        ld (Pressed), a
        ret

; A number that can't be guessed, in A.
Random:
        push hl
        ld hl, (Seed)
        ld a, h
        rra
        ld a, l
        rra
        xor h
        ld h, a
        ld a, l
        rra
        ld a, h
        rra
        xor l
        ld l, a
        xor h
        ld h, a
        ld (Seed), hl
        pop hl
        ret

; Letters: from space to Z, at the start of the video memory.
.ifndef NOLETTERS
LoadFont:
        ld hl, WRITE
        rst $08
        ld hl, Font
        ld bc, 59 * 32
        jp Copy
.endif

; Writes what's at DE, up to a 0, at HL in the picture: NAMES + (down * 32 + across) * 2.
Print:
        ld a, h
        or WRITE >> 8
        ld h, a
        rst $08
-:      ld a, (de)
        or a
        ret z
        sub ' '
        out (VDP), a
        inc de
        ld a, 0
        nop
        out (VDP), a
        jr -

; Sprites are lined up in memory, then all sent at once.
HideSprites:
        xor a
        ld (SpriteCount), a
        ret
; One at D across and E down, with tile A.
AddSprite:
        push hl
        push bc
        ld b, a
        ld a, (SpriteCount)
        cp 64
        jr nc, +
        ld c, a
        inc a
        ld (SpriteCount), a
        ld a, c
        ld hl, SpriteY
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld (hl), e
        ld a, c
        add a, a
        ld hl, SpriteX
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld (hl), d
        inc hl
        ld (hl), b
+:      pop bc
        pop hl
        ret
; A different one goes first each time: only eight on a line are drawn.
SendSprites:
        ld a, (SpriteCount)
        or a
        jr z, _none
        ld b, a
        ld a, (SpriteTurn)
        add a, 5
-:      cp b
        jr c, +
        sub b
        jr -
+:      ld (SpriteTurn), a
        ld e, a
        ld d, 0
        ld hl, WRITE|SPRITES
        call _address
        ld c, b
        ld hl, SpriteY
        add hl, de
        push de
-:      ld a, (hl)
        out (VDP), a
        inc hl
        inc e
        ld a, e
        cp c
        jr nz, +
        ld e, 0
        ld hl, SpriteY
+:      djnz -
        ld a, c
        cp 64
        ld a, $D0
        jr z, +
        out (VDP), a
+:      pop de
        ld hl, WRITE|SPRITES + $80
        call _address
        ld b, c
        ld hl, SpriteX
        add hl, de
        add hl, de
-:      ld a, (hl)
        out (VDP), a
        inc hl
        inc e
        ld a, (hl)
        out (VDP), a
        inc hl
        ld a, e
        cp c
        jr nz, +
        ld e, 0
        ld hl, SpriteX
+:      djnz -
        ret
_none:
        ld hl, WRITE|SPRITES
        call _address
        ld a, $D0
        out (VDP), a
        ret
_address:
        ld a, l
        out (CTRL), a
        ld a, h
        out (CTRL), a
        ret
