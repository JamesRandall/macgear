; Clay: a game for a Light Phaser, which here is the mouse. Two barrels, ten
; clays, and then ten faster ones: miss more than half and that's that.
; Without one, a pad's directions move the sights and 1 fires.
;
; When the trigger's pulled the picture goes white, and the Phaser sees the
; beam go past where it's pointing: the video chip's counters say where that is.

.system mastersystem
.title "Clay"
.author "MacGear"
.about "For a Light Phaser"

.include "lib/start.inc"
.include "lib/music.inc"

.define FIELD   64              ; where things are in the video memory
.define THINGS  300 - 256
.define AIM     THINGS + 28     ; (each thing's 16 across: four tiles)
.define SHELL   THINGS + 32
.define PEDALS  $DD             ; the port with the Phaser's light in it

.ramsection "Clay" slot 3
ClayX           dw              ; in 256ths
ClayY           dw
SpeedX          dw
SpeedY          dw
Flying          db              ; 1 when it's up, 2 when it's in bits
Bits            db              ; for how long
Wait_           db              ; till the next
Thrown          db              ; of this ten
Hits            db              ; of them
Round           db
Shells          db
Score           dsb 2           ; two figures in each, the last first
Best            dsb 2
Playing_        db
AimX            db              ; the sights, for a pad
AimY            db
ByPad           db
White           db              ; the picture's to go white: 1 till it has, 2 while it is
Dirty           db
Words           dw
.ends

Begin:
        call LoadFont
        ld hl, WRITE + FIELD * 32
        rst $08
        ld hl, FieldTiles
        ld bc, FieldCount * 32
        call Copy
        ld hl, LogoTiles
        ld bc, LogoCount * 32
        call Copy
        ld hl, WRITE + (THINGS + 256) * 32
        rst $08
        ld hl, Things
        ld bc, ThingsEnd - Things
        call Copy
        ld hl, WRITE|NAMES
        rst $08
        ld hl, FieldPlan
        ld bc, 32 * 24 * 2
        call Copy
        call SendColours
        ld a, 128
        ld (AimX), a
        ld a, 90
        ld (AimY), a
        ld a, $10
        ld (Best + 1), a
        xor a
        ld (Best), a
        call FindFM
        call Title
        call ScreenOn
        ei

Main:
        call Wait
        call ReadPad
        call HideSprites
        call Sights
        ld a, (Playing_)
        or a
        jr nz, +
        call Fly                ; before it's begun, they go over by themselves
        ld a, (Pressed)
        and ONE|TWO|START
        call nz, NewGame
        jr _draw
+:      call Fly
        ld a, (Pressed)
        and ONE
        call nz, Shoot
        call Rounds
_draw:
        ld a, 1
        ld (Ready), a
        jr Main

OnFrame:
        ld a, (White)
        dec a
        jr nz, +
        ; Everything white, for a picture.
        ld hl, WRITE|COLOURS
        rst $08
        ld a, $3F
        ld bc, 32
        call Fill
        ld a, 2
        ld (White), a
        jp Music
+:      dec a
        jr nz, +
        ld (White), a
        call SendColours
+:      ld a, (Ready)
        or a
        jr z, +
        xor a
        ld (Ready), a
        call SendSprites
+:      ld a, (Dirty)
        or a
        call nz, SendScore
        ld hl, (Words)
        ld a, h
        or l
        call nz, SendWords
        jp Music

SendColours:
        ld hl, WRITE|COLOURS
        rst $08
        ld hl, FieldColours
        ld bc, 32 << 8 | VDP
        otir
        ret

; MARK: The game

Title:
        xor a
        ld (Playing_), a
        ld (Flying), a
        ld (Round), a
        ld a, 60
        ld (Wait_), a
        ld a, 1
        ld (Dirty), a
        ld hl, Welcome
        ld (Words), hl
        ld hl, March
        jp StartMusic

NewGame:
        xor a
        ld (Score), a
        ld (Score + 1), a
        ld (Round), a
        ld (Flying), a
        inc a
        ld (Playing_), a
        ld (Dirty), a
        call StopMusic
        ld hl, 1
        ld (Words), hl
NewRound:
        xor a
        ld (Thrown), a
        ld (Hits), a
        inc a
        ld (Dirty), a
        ld a, 100
        ld (Wait_), a
        ret

; After ten, there's either another ten or there isn't.
Rounds:
        ld a, (Flying)
        or a
        ret nz
        ld a, (Thrown)
        cp 10
        ret nz
        ld a, (Wait_)
        cp 1
        ret nz
        ld a, (Hits)
        cp 5
        jr c, _over
        ld hl, Round
        ld a, (hl)
        cp 7
        jr nc, +
        inc (hl)
+:      ld hl, Fanfare
        call PlaySound
        jr NewRound
_over:
        ld hl, (Score)          ; the best yet?
        ld de, (Best)
        or a
        sbc hl, de
        jr c, +
        ld hl, (Score)
        ld (Best), hl
+:      ld hl, Finished
        ld (Words), hl
        ld b, 200
-:      push bc
        call Wait
        pop bc
        djnz -
        jp Title

; The clay: thrown, going, or in bits.
Fly:
        ld a, (Flying)
        or a
        jr z, _waiting
        dec a
        jp nz, _broken
        ld hl, (ClayX)
        ld de, (SpeedX)
        add hl, de
        ld (ClayX), hl
        ld a, h
        ld hl, (ClayY)
        ld de, (SpeedY)
        add hl, de
        ld (ClayY), hl
        ld l, a
        ld a, h                 ; it's down when it's back behind the trees, or off the side
        cp 142
        jr nc, _down
        ld a, l
        cp 3
        jr c, _down
        cp 240
        jr nc, _down
        ld hl, 5                ; down's faster all the time
        add hl, de
        ld (SpeedY), hl
        call _look
        jp _pair
_down:
        xor a
        ld (Flying), a
        ld a, 40
        ld (Wait_), a
        ld a, (Playing_)
        or a
        ret z
        ld hl, Lost
        jp PlaySound
_waiting:
        ld hl, Wait_
        ld a, (hl)
        or a
        jr z, _throw
        dec (hl)
        ret
_throw:
        ld a, (Playing_)
        or a
        jr z, +
        ld hl, Thrown
        ld a, (hl)
        cp 10
        ret z
        inc (hl)
+:      ld a, 2
        ld (Shells), a
        ld a, 1
        ld (Flying), a
        ld (Dirty), a
        ; How fast: across by some, and up by some, and both by more each round.
        ld a, (Round)
        add a, a
        add a, a
        add a, a
        add a, a
        ld c, a
        call Random
        and $7F
        add a, c
        ld l, a
        ld h, 0
        ld de, $B0
        add hl, de
        ld b, 14
        call Random
        rlca
        jr c, +
        ld b, 226               ; from the other side
        ex de, hl
        ld hl, 0
        or a
        sbc hl, de
+:      ld (SpeedX), hl
        ld c, 0
        ld (ClayX), bc
        ld hl, 140 << 8
        ld (ClayY), hl
        call Random
        and $7F
        ld l, a
        ld h, 0
        ld de, -$2F0
        add hl, de
        ld (SpeedY), hl
        ld hl, Spring
        jp PlaySound
_broken:
        ld hl, Bits
        dec (hl)
        ld a, (hl)
        jr nz, +
        xor a
        ld (Flying), a
        ld a, 40
        ld (Wait_), a
        ret
+:      ld hl, ClayY + 1
        bit 0, a
        jr z, +
        inc (hl)
+:      cp 16                   ; three pictures of it, further and further apart
        ld a, THINGS + 16
        jr nc, _pair
        ld a, (Bits)
        cp 8
        ld a, THINGS + 20
        jr nc, _pair
        ld a, THINGS + 24
; Two sprites, with tile A first, where the clay is.
_pair:
        ld c, a
        ld a, (ClayX + 1)
        ld d, a
        ld a, (ClayY + 1)
        ld e, a
        ld a, c
Pair:
        push af
        call AddSprite
        pop af
        add a, 2
        ld c, a
        ld a, d
        add a, 8
        ld d, a
        ld a, c
        jp AddSprite
; The higher, the further off, and so the smaller: its tile's in A.
Fly._look:
        ld a, (ClayY + 1)
        cp 110
        ld c, THINGS
        jr nc, +
        ld c, THINGS + 4
        cp 80
        jr nc, +
        ld c, THINGS + 8
        cp 48
        jr nc, +
        ld c, THINGS + 12
+:      ld a, c
        ret

; Where a pad's pointing.
Sights:
        ld a, (Held)
        and UP|DOWN|LEFT|RIGHT
        ld c, a
        jr z, +
        ld (ByPad), a
+:      ld hl, AimX
        ld a, (hl)
        bit 2, c
        jr z, +
        sub 3
        jr nc, +
        xor a
+:      bit 3, c
        jr z, +
        add a, 3
        jr nc, +
        ld a, 255
+:      ld (hl), a
        inc hl
        ld a, (hl)
        bit 0, c
        jr z, +
        sub 3
        jr nc, +
        xor a
+:      bit 1, c
        jr z, +
        add a, 3
        cp 180
        jr c, +
        ld a, 180
+:      ld (hl), a
        ld e, a
        ld a, (ByPad)
        or a
        ret z
        ld a, e
        sub 8
        ld e, a
        ld a, (AimX)
        sub 8
        ld d, a
        ld a, AIM
        jp Pair

; The trigger.
Shoot:
        ld a, (Shells)
        or a
        ret z
        dec a
        ld (Shells), a
        ld a, 1
        ld (Dirty), a
        ld (White), a
        ld hl, Shot
        call PlaySound
        call Wait               ; it goes white with this
        ld a, (ByPad)
        or a
        jr nz, _pad
-:      in a, (VCOUNT)          ; from the top,
        cp 192
        jr nc, -
        ; till the light's seen, or the picture's over.
-:      in a, (PEDALS)
        and $40
        jr z, _seen
        in a, (VCOUNT)
        cp 192
        jr c, -
        ret
_seen:
        in a, (VCOUNT)          ; it starts to see a little above where it's pointing
        add a, 5
        ld e, a
        in a, ($7F)             ; the counter's in twos, and it began before the picture did
        sub 5
        add a, a
        ld d, a
        jr _judge
_pad:
        ld a, (AimX)
        ld d, a
        ld a, (AimY)
        ld e, a
_judge:
        ld a, (Flying)
        dec a
        ret nz
        ld a, (ClayX + 1)       ; within ten of the middle of it
        add a, 8
        sub d
        jr nc, +
        neg
+:      cp 13
        ret nc
        ld a, (ClayY + 1)
        add a, 5
        sub e
        jr nc, +
        neg
+:      cp 13
        ret nc
        ; Got it: 10, and what the round is, and more for the first barrel.
        ld a, 2
        ld (Flying), a
        ld a, 24
        ld (Bits), a
        ld hl, Hits
        inc (hl)
        ld a, (Shells)
        or a
        ld a, $10
        jr nz, +
        ld a, $05
+:      ld c, a
        ld a, (Round)
        add a, c
        ld hl, Score
        add a, (hl)
        daa
        ld (hl), a
        inc hl
        ld a, 0
        adc a, (hl)
        daa
        ld (hl), a
        ld hl, Smash
        jp PlaySound

; MARK: Words

SendScore:
        xor a
        ld (Dirty), a
        ld hl, WRITE + NAMES + (22 * 32 + 1) * 2
        rst $08
        ld de, _score
        call _word
        ld hl, Score + 1
        call _figures
        ld de, _hits
        call _word
        ld a, (Hits)
        call _two
        ld de, _of
        call _word
        ld a, (Thrown)
        call _two
        ld de, _best
        call _word
        ld hl, Best + 1
        call _figures
        ret
_score: .db "SCORE ", 0
_hits:  .db "  HIT ", 0
_of:    .db "/", 0
_best:  .db "  BEST ", 0
_word:
        ld a, (de)
        or a
        ret z
        sub ' '
        call _letter
        inc de
        jr _word
_figures:
        ld b, 2
-:      ld a, (hl)
        rrca
        rrca
        rrca
        rrca
        call _figure
        ld a, (hl)
        call _figure
        dec hl
        djnz -
        ret
_two:                           ; up to ten
        cp 10
        jr c, +
        ld a, '1' - ' '
        call _letter
        xor a
+:
_figure:
        and 15
        add a, '0' - ' '
_letter:
        out (VDP), a
        ex (sp), hl
        ex (sp), hl
        xor a
        out (VDP), a
        ret

; As Minnow has it: the field's put back, then two lines, and its name if it's wanted.
SendWords:
        ld de, 0
        ld (Words), de
        push hl
        ld hl, WRITE + NAMES + (6 * 32 + 6) * 2
        ld de, FieldPlan + (6 * 32 + 6) * 2
        ld b, 9
--:     push bc
        rst $08
        push hl
        ex de, hl
        ld bc, 40 << 8 | VDP
        otir
        ld de, 24
        add hl, de
        ex de, hl
        pop hl
        ld bc, 64
        add hl, bc
        pop bc
        djnz --
        pop hl
        ld a, h
        or a
        ret z
        ld b, 2
-:      ld e, (hl)
        inc hl
        ld d, (hl)
        inc hl
        push bc
        ex de, hl
        call Print
        pop bc
        inc de
        ex de, hl
        djnz -
        ld a, (hl)
        or a
        ret z
        ld hl, LogoPlan
        ld de, WRITE + NAMES + (6 * 32 + 12) * 2
        ld b, 2
-:      push bc
        ex de, hl
        rst $08
        push hl
        ex de, hl
        ld bc, 16 << 8 | VDP
        otir
        ex de, hl
        pop hl
        ld bc, 64
        add hl, bc
        ex de, hl
        pop bc
        djnz -
        ret

.macro At args across, down
        .dw NAMES + (down * 32 + across) * 2
.endm
Welcome:
        At 8, 10
        .db "PULL THE TRIGGER", 0
        At 9, 12
        .db "OR PRESS START", 0, 1
Finished:
        At 11, 9
        .db "ALL MISSED", 0
        At 8, 11
        .db "TOO MANY, ANYWAY", 0, 0

; MARK: Sounds

.macro Tone args how, quiet
        .dw how
        .db quiet
.endm
Shot:
        Tone 300, 0
        Tone 700, 0
        Tone 420, 1
        Tone 900, 2
        Tone 640, 4
        Tone 1000, 6
        Tone 800, 9
        Tone 1000, 12
        Tone 0, $FF
Spring:
        Tone 500, 4
        Tone 380, 4
        Tone 440, 5
        Tone 300, 6
        Tone 350, 8
        Tone 240, 10
        Tone 0, $FF
Smash:
        Tone 90, 1
        Tone 60, 1
        Tone 110, 2
        Tone 50, 3
        Tone 80, 3
        Tone 45, 5
        Tone 70, 6
        Tone 40, 8
        Tone 60, 10
        Tone 0, $FF
Lost:
        Tone 700, 3
        Tone 760, 4
        Tone 840, 5
        Tone 940, 7
        Tone 1000, 9
        Tone 0, $FF
Fanfare:
.macro Rung args how
        Tone how, 2
        Tone how, 2
        Tone how, 3
        Tone how, 4
        Tone how, 7
.endm
        Rung 285
        Rung 214
        Rung 170
        Rung 143
        Rung 170
        Rung 143
        Rung 107
        Tone 0, $FF

; A march, in B flat.
March:
        .db 7
        .dw _one, _two, _three, _drums
_one:
        .db VOICE + 1, LOUD + 2
-:      .db LONG + 2, F4, LONG + 1, F4, F4, LONG + 2, As4, As4, C5, C5, LONG + 4, D5
        .db LONG + 2, D5, LONG + 1, C5, D5, LONG + 2, Ds5, D5, C5, As4, LONG + 4, C5
        .db LONG + 2, F4, LONG + 1, F4, F4, LONG + 2, As4, As4, C5, C5, LONG + 4, D5
        .db LONG + 2, G5, F5, Ds5, D5, LONG + 2, C5, LONG + 1, C5, D5, LONG + 4, As4
        .db AGAIN
        .dw -
_two:
        .db VOICE + 0, LOUD + 3, LONG + 2
-:      .db As2, F3, As2, F3, F2, F3, As2, F3, As2, F3, Ds3, G3, F3, A3, F2, F3
        .db As2, F3, As2, F3, F2, F3, As2, F3, Ds3, G3, As2, F3, F2, F3, As2, F2
        .db AGAIN
        .dw -
_three:
        .db VOICE + 3, LOUD + 5, LONG + 1
-:      .db REST, D4, REST, D4, REST, D4, REST, D4, REST, Ds4, REST, Ds4, REST, D4, REST, D4
        .db AGAIN
        .dw -
_drums:
        .db LONG + 1
-:      .db KICK, HAT, SNARE, HAT, KICK, HAT, SNARE, SNARE, AGAIN
        .dw -

.include "lib/clay.inc"

.bank 1 slot 1
.org $4000
.include "lib/font.inc"
