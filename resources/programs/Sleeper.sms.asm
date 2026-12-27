; Sleeper: a train going by, for the Master System. Up and down turn the
; hours, left and right slow it and hurry it, and 1's the whistle. 2 stops and
; starts the music, which is on the FM chip if there is one.
;
; There's one picture, 32 characters across, and nothing in it moves by
; itself: every eighth line interrupts, and what's below it is scrolled by a
; different amount. The further off, the slower it goes. Only the smoke's
; made of sprites.

.system mastersystem
.title "Sleeper"
.author "MacGear"
.about "A train going by"
.define NOLETTERS 1

.include "lib/start.inc"
.include "lib/music.inc"

.define SMOKE   330 - 256       ; where the smoke is in the video memory, as sprites have it
.define PUFFS   7
.define ROWS    24
.define FUNNEL  228

.ramsection "Sleeper" slot 3
Scroll_         dsb ROWS + 1    ; how far along each eight lines are
RowAt           dw
Gone            dsb 3           ; how far the train's gone, in 256ths first
Pace            db
Hour            db
Tint            db
Turning         db              ; the wheels
PuffX           dsb PUFFS
PuffY           dsb PUFFS
PuffAge         dsb PUFFS
Nudge           db
Dots            dw
Quiet_          db
.ends

Begin:
        ld hl, WRITE
        rst $08
        ld hl, ViewTiles
        ld bc, ViewCount * 32
        call Copy
        ld hl, WRITE + (SMOKE + 256) * 32
        rst $08
        ld hl, Puffs
        ld bc, 6 * 32
        call Copy
        ld hl, WRITE|NAMES
        rst $08
        ld hl, ViewPlan
        ld bc, 32 * 24 * 2
        call Copy
        ld hl, REG|$700         ; (what's round the outside's black)
        rst $08
        ld a, 5
        ld (Pace), a
        ld a, 3
        ld (Hour), a
        ld a, 1
        ld (Tint), a
        ld hl, Scroll_ + 1
        ld (RowAt), hl
        call FindFM
        ld hl, Song
        call StartMusic
        ld hl, Row
        ld a, 7
        call SetLine
        ld hl, REG|$36          ; (and the first column's hidden, where the scrolling shows)
        rst $08
        call ScreenOn
        ei

Main:
        call Wait
        call ReadPad
        ld a, (Pressed)
        ld c, a
        ld hl, Hour
        rrca
        jr nc, +
        inc (hl)
        call _tint
+:      bit 1, c
        jr z, +
        dec (hl)
        call _tint
+:      ld hl, Pace
        bit 2, c
        jr z, +
        ld a, (hl)
        or a
        jr z, +
        dec (hl)
+:      bit 3, c
        jr z, +
        ld a, (hl)
        cp 12
        jr z, +
        inc (hl)
+:      bit 4, c
        jr z, +
        ld hl, Whistle
        call PlaySound
+:      bit 5, c
        jr z, +
        ld hl, Song
        ld a, (Playing)
        or a
        push af
        call nz, StopMusic
        pop af
        call z, StartMusic
+:      call Go
        call HideSprites
        call Smoke
        ld a, 1
        ld (Ready), a
        jr Main
_tint:
        ld a, 1
        ld (Tint), a
        ret

OnFrame:
        ld a, (Scroll_)         ; the top's what it is before any line's interrupted
        ld l, a
        ld h, $88
        rst $08
        ld hl, Scroll_ + 1
        ld (RowAt), hl
        ld a, (Ready)
        or a
        jr z, +
        xor a
        ld (Ready), a
        call SendSprites
+:      ld a, (Tint)
        or a
        call nz, SendColours
        ; The wheels: two of the colours change places.
        ld hl, WRITE|COLOURS + 14
        rst $08
        ld a, (Turning)
        and 1
        ld a, $15
        jr z, +
        xor a
+:      ld c, a
        out (VDP), a
        xor $15
        nop
        out (VDP), a
        jp Music

; Every eighth line: the next eight's scroll.
Row:
        ld hl, (RowAt)
        ld a, (hl)
        out (CTRL), a
        ld a, $88
        out (CTRL), a
        inc hl
        ld (RowAt), hl
        jp LineDone

SendColours:
        xor a
        ld (Tint), a
        ld hl, WRITE|COLOURS
        rst $08
        ld a, (Hour)
        and 3
        add a, a                ; 16 bytes each
        add a, a
        add a, a
        add a, a
        ld e, a
        ld d, 0
        ld hl, Hours
        add hl, de
        push hl
        ld bc, 16 << 8 | VDP
        otir
        pop hl                  ; the sprites have the same
        ld b, 16
        otir
        ret

; On it goes: and everything else goes back.
Go:
        ld a, (Pace)
        rrca                    ; half a dot for each
        ld e, a
        and $7F
        ld d, a
        ld a, e
        and $80
        ld e, a
        ld hl, (Gone)
        add hl, de
        ld (Gone), hl
        ld a, (Gone + 2)
        adc a, 0
        ld (Gone + 2), a
        ld a, h                 ; every eight dots, the wheels have turned
        rrca
        rrca
        rrca
        ld (Turning), a
        ld a, (Gone + 2)        ; HL's now how far, in dots
        ld l, h
        ld h, a
        ld (Dots), hl
        ; What's behind goes slower.
        ld ix, Scroll_
        ld de, _strips
        ld c, 4
--:     ld hl, (Dots)
        ld a, (de)              ; how many times to halve it,
        inc de
        ld b, a
-:      srl h
        rr l
        djnz -
        ld a, (de)              ; and how many rows go at that
        inc de
        ld b, a
        ld a, l
        neg
-:      ld (ix + 0), a
        inc ix
        djnz -
        dec c
        jr nz, --
        ; The train itself sways about a little: it's not quite keeping up with us.
        ld a, (Frames)
        rrca
        rrca
        rrca
        and 31
        ld e, a
        ld d, 0
        ld hl, _sway
        add hl, de
        ld a, (hl)
        ld (Nudge), a
        ld hl, Scroll_ + 16
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        ; The track goes by at the speed we do, and the bank in front half as fast again.
        ; (The last of them is still going by at the end of the picture.)
        ld hl, (Dots)
        ld a, l
        neg
        ld (Scroll_ + 19), a
        srl h
        ld a, l
        rra
        add a, l
        neg
        ld hl, Scroll_ + 20
        ld b, 5
-:      ld (hl), a
        inc hl
        djnz -
        ret
_strips: ; the sky, the mountains, the nearer ones and the fields
        .db 7, 8, 4, 3, 3, 2, 2, 3
_sway:  .db 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 5, 5, 5, 4, 4, 4, 3, 3, 2, 2, 1, 1, 0, 0, 0, -1, -1, -1, -1, 0

; Smoke, from the funnel: it's left behind, and gets bigger as it goes up.
Smoke:
        ld a, (Pace)
        or a
        jr z, _drift
        ld a, (Frames)
        and 15
        jr nz, _drift
        ld hl, PuffAge          ; the one that's gone, if one has
        ld b, PUFFS
-:      ld a, (hl)
        or a
        jr z, +
        inc hl
        djnz -
        jr _drift
+:      ld (hl), 100
        ld de, PuffX - PuffAge
        add hl, de
        ld a, (Nudge)
        add a, FUNNEL - 4
        ld (hl), a
        ld de, PuffY - PuffX
        add hl, de
        ld (hl), 122
_drift:
        ld ix, PuffX
        ld b, PUFFS
-:      push bc
        ld a, (ix + PuffAge - PuffX)
        or a
        jr z, _next
        dec a
        ld (ix + PuffAge - PuffX), a
        ld c, a
        and 3
        jr nz, +
        dec (ix + PuffY - PuffX)
+:      ld a, (Pace)            ; back it goes, by some of how fast we are
        srl a
        srl a
        ld b, a
        ld a, c
        and 1
        add a, b
        ld b, a
        ld a, (ix + 0)
        sub b
        jr nc, +
        ld (ix + PuffAge - PuffX), 0
        jr _next
+:      ld (ix + 0), a
        ld d, a
        ld e, (ix + PuffY - PuffX)
        ld a, c
        cp 80
        ld b, SMOKE
        jr nc, +
        ld b, SMOKE + 2
        cp 50
        jr nc, +
        ld b, SMOKE + 4
+:      ld a, b
        call AddSprite
_next:
        pop bc
        inc ix
        djnz -
        ret

Whistle:
.repeat 3
        .dw 226
        .db 3
        .dw 214
        .db 4
.endr
.repeat 2
        .dw 285
        .db 15
.endr
.repeat 14
        .dw 226
        .db 2
        .dw 214
        .db 3
.endr
.repeat 4
        .dw 230
        .db 6
        .dw 218
        .db 8
.endr
        .dw 0
        .db $FF

; The tune: in G, twelve bars and round again, with the wheels keeping time.
Song:
        .db 8
        .dw _one, _two, _three, _drums
_one:
        .db VOICE + 2, LOUD + 1
-:      .db LONG + 8, REST
        .db LONG + 2, D4, G4, LONG + 3, B4, LONG + 1, A4, LONG + 4, G4, LONG + 4, E4
        .db LONG + 2, D4, G4, LONG + 3, B4, LONG + 1, C5, LONG + 8, D5
        .db LONG + 2, E5, D5, LONG + 3, C5, LONG + 1, E5, LONG + 4, D5, LONG + 4, B4
        .db LONG + 2, A4, B4, LONG + 3, C5, LONG + 1, B4, LONG + 8, A4
        .db LONG + 2, D4, G4, LONG + 3, B4, LONG + 1, D5, LONG + 4, G5, LONG + 4, Fs5
        .db LONG + 2, E5, G5, LONG + 3, E5, LONG + 1, D5, LONG + 8, B4
        .db LONG + 2, C5, E5, LONG + 3, D5, LONG + 1, B4, LONG + 4, A4, LONG + 4, Fs4
        .db LONG + 4, G4, LONG + 2, A4, B4, LONG + 8, G4
        .db AGAIN
        .dw -
_two:
        .db VOICE + 1, LOUD + 3, LONG + 2
        .db G2, D3, G2, D3
-:      .db PLAY
        .dw _walk
        .db 0, PLAY
        .dw _walk
        .db 0, PLAY
        .dw _walk
        .db 5, PLAY
        .dw _walk
        .db -5, PLAY
        .dw _walk
        .db 0, PLAY
        .dw _walk
        .db -3, PLAY
        .dw _walk
        .db 5, PLAY
        .dw _walk
        .db 0, G2, D3, G2, D3, AGAIN
        .dw -
_walk:  .db G2, D3, B2, D3, G2, D3, B2, D3, RETURN
_three:
        .db VOICE + 3, LOUD + 4, LONG + 1
        .db PLAY
        .dw _half
        .db 0
-:      .db PLAY
        .dw _roll
        .db 0, PLAY
        .dw _roll
        .db 0, PLAY
        .dw _roll
        .db 5, PLAY
        .dw _roll
        .db -5, PLAY
        .dw _roll
        .db 0, PLAY
        .dw _roll
        .db -3, PLAY
        .dw _roll
        .db 5, PLAY
        .dw _roll
        .db 0, PLAY
        .dw _half
        .db 0, AGAIN
        .dw -
_roll:  .db G3, B3, D4, G4, D4, B3, G3, B3, D4, G4, D4, B3, G3, B3, D4, B3, RETURN
_half:  .db G3, B3, D4, G4, D4, B3, G3, B3, RETURN
_drums:
        .db LONG + 1
-:      .db KICK, HAT, REST, HAT, SNARE, HAT, REST, HAT, AGAIN
        .dw -

.include "lib/sleeper.inc"
