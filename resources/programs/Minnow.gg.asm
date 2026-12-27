; Minnow: a small game for the Game Gear. The directions swim, and 1 or 2's a
; burst of speed, for as long as there's breath. Eat what's smaller than you,
; and you'll grow; keep away from what isn't. Pike are never smaller.
; Fully grown, there's deeper water to start again in.
;
; Start begins, and pauses. The best score's kept in the cartridge.

.system gamegear
.title "Minnow"
.author "MacGear"
.about "A small fish in a pond"
.define GAMEGEAR 1

.include "lib/start.inc"
.include "lib/music.inc"

.define SEA     64              ; where things are in the video memory, 32 bytes each
.define SHOAL   256 + 16
.define SIDE    76              ; how many of those are fish facing right: as many again face left
.define BUBBLE  16 + SIDE * 2
.define CRUMB   BUBBLE + 2

.define MOST    7               ; how many other fish there can be
.define BUBBLES 4
.define WEST    48              ; the part of the sprites' space that's on the screen
.define EAST    208
.define TOP     40
.define BED     148

.define NOBODY  $FF             ; the fish: what's here, then who eats whom goes by their order
.define SHRIMP  0
.define FRY     1
.define PERCH   2
.define BREAM   3
.define PIKE    4
.define ME      5               ; and at three sizes

.struct Fish
Kind            db
X               dw              ; in 256ths, across the whole of what the video chip has
Speed           dw
Y               db
Bob             db
.endst
.define FISH    7

.ramsection "Minnow" slot 3
Others          instanceof Fish MOST
MyX             dw
MyY             dw
GoX             dw
GoY             dw
Left_           db              ; not 0 if it's facing left
Size            db
Eaten           db              ; towards the next size
Lives           db
Safe            db              ; for how much longer nothing can hurt it
Breath          db
Score           dsb 3           ; two figures in each, the last first
Best            dsb 3
Depth           db
Playing_        db              ; 0 before it's begun, 1 when it has, and 2 when it's over
Over            db
Stopped         db              ; paused
NextFish        db
Dirty           db              ; there's something new to say at the top
Tint            db              ; or the colours have changed
Words           dw              ; what's to be said in the middle, or 1 for nothing
WaveAt          dw
BubbleX         dsb BUBBLES
BubbleY         dsb BUBBLES     ; 0 for none
CrumbX          db
CrumbY          db
Crumbs          db
.ends

; MARK: Beginning

Begin:
        call LoadFont
        ld hl, WRITE + SEA * 32
        rst $08
        ld hl, SeaTiles
        ld bc, SeaCount * 32
        call Copy
        ld hl, LogoTiles        ; (straight after)
        ld bc, LogoCount * 32
        call Copy
        ; The fish, then the same again facing the other way.
        ld hl, WRITE + SHOAL * 32
        rst $08
        ld hl, FishTiles
        ld bc, FishEnd - FishTiles
        call Copy
        call TurnFish
        ld hl, BubbleTiles
        ld bc, 4 * 32
        call Copy
        call DrawSea
        call LoadBest
        ld hl, Waves
        ld (WaveAt), hl
        call Title
        ld hl, Wave
        ld a, 7
        call SetLine
        call ScreenOn
        ei

Main:
        call Wait
        call ReadPad
        ld a, (Pressed)
        and START
        jr z, +
        ld a, (Playing_)
        dec a
        jr z, _pause
        call NewGame
        jr +
_pause:
        ld a, (Stopped)
        xor 1
        ld (Stopped), a
        ld hl, Resting
        jr nz, _say
        ld hl, 1
_say:
        ld (Words), hl
+:      ld a, (Stopped)
        or a
        jr nz, Main
        call HideSprites
        ld a, (Playing_)
        dec a
        call z, Swim
        call MoveBubbles
        call MoveOthers
        ld a, 1
        ld (Ready), a
        ld a, (Playing_)
        cp 2
        jr nz, Main
        ld hl, Over             ; it's over, and says so for a while
        dec (hl)
        call z, Title
        jr Main

; Everything that's sent to the video chip is sent from here, as the picture ends.
OnFrame:
        ld hl, REG|$800
        rst $08
        ld a, (Ready)
        or a
        jr z, +
        xor a
        ld (Ready), a
        call SendSprites
+:      ld a, (Tint)
        or a
        call nz, SendColours
        ld a, (Dirty)
        or a
        call nz, SendScore
        ld hl, (Words)
        ld a, h
        or l
        call nz, SendWords
        ld a, (Frames)          ; the ripples go down a line every four
        rrca
        rrca
        and 31
        ld l, a
        ld h, 0
        ld de, Waves
        add hl, de
        ld (WaveAt), hl
        ld a, (Stopped)
        or a
        ret nz
        jp Music

; The water ripples: every eighth line, what follows is moved along a bit, or back.
Wave:
        in a, (VCOUNT)
        cp TOP
        jp c, LineDone
        ld hl, (WaveAt)
        ld a, (hl)
        out (CTRL), a
        ld a, $88
        out (CTRL), a
        inc hl
        ld (WaveAt), hl
        jp LineDone
Waves:
.repeat 2
        .db 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -1, -1, -1, -1, -1, 0, 0, 0, 0, 0, 0, 0
.endr

; MARK: The picture

DrawSea:
        ld hl, WRITE|NAMES
        rst $08
        ld hl, SeaPlan
        ld bc, 32 * 24 * 2
        jp Copy

; Fish facing left: each row of dots the other way round, and their columns the other way about.
TurnFish:
        ld ix, _shapes
-:      ld a, (ix + 0)          ; how many columns a fish has
        or a
        ret z
        ld b, a
        ld l, (ix + 1)
        ld h, (ix + 2)
        inc ix
        inc ix
        inc ix
--:     push hl                 ; from its last to its first
        ld c, 64
_dots:
        ld a, (hl)
        inc hl
        push bc
        ld b, 8
_turn:
        rrca
        rl c
        djnz _turn
        ld a, c
        pop bc
        out (VDP), a
        dec c
        jr nz, _dots
        pop hl
        ld de, -64
        add hl, de
        djnz --
        jr -
; How many columns, and where the last of them is: for both of the ways each has of holding its tail.
.macro Shape args columns, first
        .db columns
        .dw FishTiles + (first + columns * 2 - 2) * 32
        .db columns
        .dw FishTiles + (first + columns * 4 - 2) * 32
.endm
_shapes:
        Shape 1, 0
        Shape 2, 4
        Shape 2, 12
        Shape 3, 20
        Shape 4, 32
        Shape 2, 48
        Shape 2, 56
        Shape 3, 64
        .db 0

SendColours:
        xor a
        ld (Tint), a
        ld hl, WRITE|COLOURS
        rst $08
        ld a, (Depth)
        and 3
        rrca                    ; 32 bytes each
        rrca
        rrca
        ld hl, Water0
        ld e, a
        ld d, 0
        add hl, de
        ld bc, 32 << 8 | VDP
        otir
        ld hl, FishColours
        ld b, 32
        otir
        ret

; The top line: the score, how near it is to growing, and lives.
SendScore:
        xor a
        ld (Dirty), a
        ld hl, WRITE + NAMES + (3 * 32 + 6) * 2
        rst $08
        ld hl, Score + 2
        call Figures
        ld a, (Playing_)
        or a
        jr z, _best
        call _space
        ; Six dashes, of which some have filled in.
        ld a, (Size)
        call Wanted
        ld c, a
        ld a, (Eaten)
        ld l, a                 ; x 6
        ld h, 0
        add hl, hl
        ld d, h
        ld e, l
        add hl, hl
        add hl, de
        ld b, 6
        ld d, 0
        ld e, c
-:      or a
        sbc hl, de
        ld a, '=' - ' '
        jr nc, +
        ld hl, 0                ; (none of the rest will have, either)
        ld a, '-' - ' '
+:      call _letter
        djnz -
        call _space
        ld a, '*' - ' '
        call _letter
        ld a, (Lives)
        add a, '0' - ' '
        call _letter
        ld b, 3
-:      call _space
        djnz -
        ret
_best:
        ld de, _word
-:      ld a, (de)
        or a
        jr z, +
        sub ' '
        call _letter
        inc de
        jr -
+:      ld hl, Best + 2
        jp Figures
_word:  .db " BEST ", 0
_space:
        xor a
_letter:
        out (VDP), a
        ex (sp), hl
        ex (sp), hl
        xor a
        out (VDP), a
        ret
; Six figures, from three bytes that end at HL.
Figures:
        ld b, 3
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
        xor a                   ; (it's kept in tens)
_figure:
        and 15
        add a, '0' - ' '
        out (VDP), a
        ex (sp), hl
        ex (sp), hl
        xor a
        out (VDP), a
        ret

; Puts up a message: two lines, each a place for it and what it says. Or puts back the sea that was there.
SendWords:
        ld de, 0
        ld (Words), de
        push hl
        ld hl, WRITE + NAMES + (8 * 32 + 6) * 2
        ld de, SeaPlan + (8 * 32 + 6) * 2
        ld b, 9                 ; the middle nine rows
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
        push hl
        ex de, hl
        ex (sp), hl
        ex de, hl
        pop hl
        push bc
        call Print
        pop bc
        inc de
        ex de, hl
        djnz -
        ld a, (hl)              ; and its name, if that's wanted
        or a
        ret z
        ld hl, LogoPlan
        ld de, WRITE + NAMES + (8 * 32 + 10) * 2
        ld b, 2
-:      push bc
        ex de, hl
        rst $08
        push hl
        ex de, hl
        ld bc, 24 << 8 | VDP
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
        .dw NAMES + ((down + 3) * 32 + across + 6) * 2
.endm
Welcome:
        At 4, 10
        .db "PRESS START", 0
        At 2, 13
        .db "EAT THE SMALLER", 0, 1
Resting:
        At 7, 8
        .db "PAUSED", 0
        At 0, 10
        .db 0, 0
Deeper:
        At 3, 7
        .db "FULLY GROWN!", 0
        At 2, 9
        .db "INTO THE DEEP...", 0, 0
Finished:
        At 5, 7
        .db "GAME OVER", 0
        At 0, 9
        .db 0, 0
NewBest:
        At 5, 7
        .db "GAME OVER", 0
        At 3, 9
        .db "THE BEST YET!", 0, 0

; MARK: The game

Title:
        xor a
        ld (Playing_), a
        ld (Depth), a
        inc a
        ld (Tint), a
        ld (Dirty), a
        ld hl, Welcome
        ld (Words), hl
        ld hl, Tune
        call StartMusic
        ld a, 2                 ; there's something of everything about
        ld (Size), a
        jp NoFish

NewGame:
        call NoFish
        ld a, 1
        ld (Playing_), a
        ld (Dirty), a
        ld (Tint), a
        ld hl, 1
        ld (Words), hl
        ld hl, Score
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        ld (Size), a
        ld (Eaten), a
        ld (Depth), a
        ld a, 3
        ld (Lives), a
        ld hl, Reel
        call StartMusic
Again:
        ld hl, 120 << 8
        ld (MyX), hl
        ld hl, 88 << 8
        ld (MyY), hl
        ld hl, 0
        ld (GoX), hl
        ld (GoY), hl
        ld a, 120
        ld (Safe), a
        ld (Breath), a
        ret

NoFish:
        ld hl, Others
        ld de, FISH
        ld b, MOST
-:      ld (hl), NOBODY
        add hl, de
        djnz -
        ld hl, BubbleY
        ld b, BUBBLES
-:      ld (hl), 0
        inc hl
        djnz -
        ret

; You.
Swim:
        ld hl, Safe
        ld a, (hl)
        or a
        jr z, +
        dec (hl)
+:      ; A burst of speed takes breath, which comes back slowly.
        ld de, 26
        ld hl, Breath
        ld a, (Held)
        and ONE|TWO
        jr z, _rest
        ld a, (hl)
        cp 4
        jr c, _slow
        sub 4
        ld (hl), a
        ld de, 60
        and 7
        call z, Blow
        jr _slow
_rest:
        ld a, (hl)
        cp 120
        jr nc, _slow
        inc (hl)
_slow:
        ld a, (Held)
        ld c, a
        ld hl, (GoX)
        rrca
        rrca
        rrca
        jr nc, +                ; left
        or a
        sbc hl, de
        ld a, 1
        ld (Left_), a
+:      bit 3, c
        jr z, +
        add hl, de
        xor a
        ld (Left_), a
+:      call Drag
        ld (GoX), hl
        ld hl, (GoY)
        bit 0, c
        jr z, +
        or a
        sbc hl, de
+:      bit 1, c
        jr z, +
        add hl, de
+:      call Drag
        ld (GoY), hl
        ld de, (MyY)
        add hl, de
        ld a, h
        cp TOP
        jr nc, +
        ld hl, TOP << 8
+:      cp BED
        jr c, +
        ld hl, BED << 8
+:      ld (MyY), hl
        ld hl, (GoX)
        ld de, (MyX)
        add hl, de
        ld a, h
        cp WEST
        jr nc, +
        ld hl, WEST << 8
+:      cp EAST - 20
        jr c, +
        ld hl, (EAST - 20) << 8
+:      ld (MyX), hl
        ; It flickers while it's safe.
        ld a, (Safe)
        and 4
        ret nz
        ld a, (Size)
        add a, ME
        ld c, a
        ld a, (MyX + 1)
        ld d, a
        ld a, (MyY + 1)
        ld e, a
        ld a, (Left_)
        ld b, a
        jp DrawFish

; Water's thick: HL loses a sixteenth.
Drag:
        push de
        ld d, h
        ld e, l
        ld b, 4
-:      sra d
        rr e
        djnz -
        or a
        sbc hl, de
        pop de
        ret

; Fish C at D across and E down, facing left if B isn't 0.
DrawFish:
        ld a, c
        add a, a
        ld hl, _looks
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld a, (hl)              ; its first tile, and how many columns
        inc hl
        ld c, (hl)
        ld l, a
        ld a, (Frames)
        and 8
        jr z, +
        ld a, c
        add a, a
        add a, l
        ld l, a
+:      ld a, b
        or a
        ld a, l
        jr z, +
        add a, SIDE
+:      ld b, c
-:      push af
        call AddSprite
        ld a, d
        add a, 8
        ld d, a
        pop af
        add a, 2
        djnz -
        ret
_looks:
        .db 16, 1, 16 + 4, 2, 16 + 12, 2, 16 + 20, 3, 16 + 32, 4, 16 + 48, 2, 16 + 56, 2, 16 + 64, 3

; Everybody else.
MoveOthers:
        ld ix, Others
        ld b, MOST
-:      push bc
        ld a, (ix + Fish.Kind)
        cp NOBODY
        jr nz, _swim
        ; There's room for one: is it time?
        ld hl, NextFish
        ld a, (hl)
        or a
        call z, NewFish
        jr _next
_swim:
        ld l, (ix + Fish.X)
        ld h, (ix + Fish.X + 1)
        ld e, (ix + Fish.Speed)
        ld d, (ix + Fish.Speed + 1)
        add hl, de
        ld (ix + Fish.X), l
        ld (ix + Fish.X + 1), h
        ld a, h
        cp 14
        jr c, _gone
        cp EAST + 3
        jr nc, _gone
        ld b, 0
        bit 7, d
        jr z, +
        inc b
+:      ld d, a
        inc (ix + Fish.Bob)
        ld a, (ix + Fish.Bob)
        rrca
        rrca
        rrca
        and 15
        ld hl, _bobs
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld a, (ix + Fish.Y)
        add a, (hl)
        ld e, a
        ld c, (ix + Fish.Kind)
        push de
        call DrawFish
        pop de
        ld a, (Playing_)
        dec a
        call z, Meet
        jr _next
_gone:
        ld (ix + Fish.Kind), NOBODY
_next:
        ld de, FISH
        add ix, de
        pop bc
        djnz -
        ld hl, NextFish
        ld a, (hl)
        or a
        ret z
        dec (hl)
        ret
_bobs:  .db 0, 0, 1, 1, 2, 2, 2, 1, 1, 0, 0, -1, -1, -1, -1, 0

; One comes in at IX, from one side or the other. The deeper it is, the sooner and the faster.
NewFish:
        ld a, (Depth)
        add a, a
        add a, a
        add a, a
        ld c, a
        ld a, 46
        sub c
        ld (hl), a
        call Random
        and 15
        ld c, a
        ld a, (Size)
        rlca
        rlca
        rlca
        rlca
        or c
        ld hl, _who
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld a, (hl)
        ld (ix + Fish.Kind), a
        call Random
        ld (ix + Fish.Bob), a
_deep:
        call Random             ; somewhere between the top and the bed
        and 127
        cp BED - TOP - 4
        jr nc, _deep
        add a, TOP + 2
        ld (ix + Fish.Y), a
        ld a, (Depth)
        inc a
        rrca
        rrca
        rrca
        and $E0
        ld e, a
        call Random
        and $7F
        add a, e
        jr nc, +
        ld a, $FF
+:      ld e, a
        ld d, 0
        ld hl, $40
        add hl, de
        call Random
        ld b, 15                ; from the left,
        rlca
        jr c, +
        ld b, EAST + 1          ; or from the right, and so going the other way
        xor a
        sub l
        ld l, a
        sbc a, a
        sub h
        ld h, a
+:      ld (ix + Fish.X + 1), b
        ld (ix + Fish.Speed), l
        ld (ix + Fish.Speed + 1), h
        ret
_who:   ; For each size you could be, who's about.
        .db SHRIMP, SHRIMP, SHRIMP, SHRIMP, SHRIMP, FRY, FRY, FRY, FRY, FRY, PERCH, PERCH, PERCH, BREAM, BREAM, PIKE
        .db SHRIMP, SHRIMP, FRY, FRY, FRY, FRY, PERCH, PERCH, PERCH, PERCH, BREAM, BREAM, BREAM, PIKE, PIKE, PIKE
        .db SHRIMP, FRY, FRY, PERCH, PERCH, PERCH, PERCH, BREAM, BREAM, BREAM, BREAM, PIKE, PIKE, PIKE, PIKE, PIKE

; The one at IX, which is at DE, might have met you.
Meet:
        ld a, (Size)
        add a, ME
        call _big               ; you're C by B,
        push bc
        ld a, (ix + Fish.Kind)
        call _big               ; and it's this
        pop hl
        ld a, (MyX + 1)         ; how much further right you are, less than it's wide,
        sub d
        jr c, +
        cp c
        ret nc
        jr _down
+:      neg                     ; or how much less far, less than you are
        cp l
        ret nc
_down:
        ld a, (MyY + 1)
        sub e
        jr c, +
        cp b
        ret nc
        jr _met
+:      neg
        cp h
        ret nc
_met:
        ld a, (Size)
        inc a
        cp (ix + Fish.Kind)
        jp c, _eaten
        ; It's smaller.
        ld a, (ix + Fish.Kind)
        ld (ix + Fish.Kind), NOBODY
        push de
        inc a
        ld c, a
        ld b, a                 ; 20 for a shrimp, and then twice as many each time
        ld a, $01
-:      add a, a
        daa
        djnz -
        call AddScore
        ld a, d
        ld (CrumbX), a
        ld a, e
        ld (CrumbY), a
        ld a, 14
        ld (Crumbs), a
        pop de
        ld hl, Gulp
        call PlaySound
        ld a, (Eaten)
        add a, c
        ld (Eaten), a
        ld c, a
        ld a, (Size)
        call Wanted
        ld b, a
        ld a, c
        cp b
        ret c
        ; You've grown.
        xor a
        ld (Eaten), a
        ld hl, Grow
        call PlaySound
        ld hl, Size
        inc (hl)
        ld a, (hl)
        cp 3
        ret c
        ; As much as you can: so down it goes.
        ld (hl), 0
        ld hl, Depth
        ld a, (hl)
        cp 3
        jr nc, +
        inc (hl)
+:      ld a, 1
        ld (Tint), a
        ld a, $99               ; (the most that can be added at once: five times)
        ld b, 5
-:      push bc
        push af
        call AddScore
        pop af
        pop bc
        djnz -
        call NoFish
        ld a, 120
        ld (Safe), a
        ld hl, Deeper
        ld (Words), hl
        ld b, 100
-:      push bc
        call Wait
        pop bc
        djnz -
        ld hl, 1
        ld (Words), hl
        ret
_eaten:
        ld a, (Safe)
        or a
        ret nz
        ld hl, Ouch
        call PlaySound
        ld hl, Lives
        dec (hl)
        ld a, 1
        ld (Dirty), a
        ld a, (hl)
        or a
        jp nz, Again
        ld a, 2
        ld (Playing_), a
        ld a, 240
        ld (Over), a
        call StopMusic
        call KeepBest
        ld hl, Finished
        jr nc, +
        ld hl, NewBest
+:      ld (Words), hl
        ret
; How big fish A is, for bumping into: a bit less than it looks.
_big:
        add a, a
        ld hl, _sizes
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld c, (hl)
        inc hl
        ld b, (hl)
        ret
_sizes: .db 6, 6, 12, 6, 12, 11, 20, 13, 28, 13, 12, 7, 12, 11, 20, 13

; How much has to be eaten at size A.
Wanted:
        ld hl, _wanted
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld a, (hl)
        ret
_wanted: .db 12, 24, 40

; A more points, times ten: two figures of them.
AddScore:
        push hl
        ld hl, Score
        add a, (hl)
        daa
        ld (hl), a
        inc hl
        ld a, 0
        adc a, (hl)
        daa
        ld (hl), a
        inc hl
        ld a, 0
        adc a, (hl)
        daa
        ld (hl), a
        ld a, 1
        ld (Dirty), a
        pop hl
        ret

; MARK: Bubbles

; One comes from where you are.
Blow:
        push hl
        push de
        ld hl, BubbleY
        ld b, BUBBLES
-:      ld a, (hl)
        or a
        jr z, +
        inc hl
        djnz -
        jr _none
+:      ld a, (MyY + 1)
        ld (hl), a
        ld de, BubbleX - BubbleY
        add hl, de
        ld a, (MyX + 1)
        add a, 6
        ld (hl), a
_none:
        pop de
        pop hl
        ret

MoveBubbles:
        ld a, (Playing_)
        dec a
        jr nz, +
        ld a, (Frames)          ; you breathe out now and then
        and 127
        call z, Blow
+:      ld hl, BubbleX
        ld b, BUBBLES
-:      push bc
        push hl
        ld d, (hl)
        ld bc, BubbleY - BubbleX
        add hl, bc
        ld a, (hl)
        or a
        jr z, _no
        dec a
        cp TOP - 2
        jr nc, +
        xor a
+:      ld (hl), a
        or a
        jr z, _no
        ld e, a
        rrca
        rrca
        rrca
        and 1
        add a, d
        ld d, a
        ld a, BUBBLE
        call AddSprite
_no:
        pop hl
        pop bc
        inc hl
        djnz -
        ld hl, Crumbs
        ld a, (hl)
        or a
        ret z
        dec (hl)
        ld a, (CrumbX)
        ld d, a
        ld a, (CrumbY)
        ld e, a
        ld hl, CrumbY
        inc (hl)
        ld a, CRUMB
        jp AddSprite

; MARK: The best score

.define KEPT    $8000           ; the cartridge's memory, when it's there: a word to know it by, then the score
LoadBest:
        ld a, 8
        ld ($FFFC), a
        ld hl, KEPT
        ld de, _mark
        ld b, 4
-:      ld a, (de)
        cp (hl)
        jr nz, _new
        inc hl
        inc de
        djnz -
        ld de, Best
        ld bc, 3
        ldir
        jr +
_new:
        ld hl, _first
        ld de, Best
        ld bc, 3
        ldir
+:      xor a
        ld ($FFFC), a
        ret
_mark:  .db "MINW"
_first: .db $00, $05, $00

; Keeps the score if it's better: and carries if it was.
KeepBest:
        ld hl, Score + 2
        ld de, Best + 2
        ld b, 3
-:      ld a, (de)
        cp (hl)
        jr c, _better
        ret nz
        dec hl
        dec de
        djnz -
        or a
        ret
_better:
        ld hl, Score
        ld de, Best
        ld bc, 3
        ldir
        ld a, 8
        ld ($FFFC), a
        ld hl, LoadBest._mark
        ld de, KEPT
        ld bc, 4
        ldir
        ld hl, Best
        ld bc, 3
        ldir
        xor a
        ld ($FFFC), a
        scf
        ret

; MARK: Sounds

Gulp:
        .dw 500
        .db 2
        .dw 420
        .db 1
        .dw 340
        .db 1
        .dw 250
        .db 3
        .dw 190
        .db 6
        .dw 0
        .db $FF
Grow:
.macro Rung args how
        .dw how
        .db 1
        .dw how
        .db 2
        .dw how
        .db 4
        .dw how
        .db 6
.endm
        Rung 428
        Rung 339
        Rung 285
        Rung 214
        Rung 170
        Rung 143
        Rung 107
        .dw 0
        .db $FF
Ouch:
        .dw 200
        .db 0
        .dw 260
        .db 0
        .dw 330
        .db 1
        .dw 420
        .db 2
        .dw 520
        .db 2
        .dw 640
        .db 3
        .dw 760
        .db 4
        .dw 880
        .db 6
        .dw 1000
        .db 9
        .dw 0
        .db $FF

.include "lib/minnow.inc"

.bank 1 slot 1
.org $4000
.include "lib/font.inc"

; The tune before it begins: a slow one, in F.
Tune:
        .db 7
        .dw _one, _two, _three, _drums
_one:
        .db VOICE + 2, LOUD + 2
-:      .db LONG + 4, A4, C5, LONG + 6, F5, LONG + 2, E5
        .db LONG + 4, D5, C5, LONG + 8, A4
        .db LONG + 4, As4, D5, LONG + 6, G5, LONG + 2, F5
        .db LONG + 4, E5, D5, LONG + 8, C5
        .db LONG + 4, F5, E5, LONG + 6, D5, LONG + 2, C5
        .db LONG + 4, D5, As4, LONG + 8, A4
        .db LONG + 4, G4, A4, LONG + 6, As4, LONG + 2, C5
        .db LONG + 4, A4, G4, LONG + 8, F4
        .db AGAIN
        .dw -
_two:
        .db VOICE + 1, LOUD + 5, LONG + 8
-:      .db F3, C4, D4, A3, As3, G3, C4, E4
        .db D4, A3, As3, F3, G3, C4, F3, C3
        .db AGAIN
        .dw -
_three:
        .db VOICE + 3, LOUD + 4, LONG + 2
-:      .db PLAY
        .dw _broken
        .db 0, PLAY
        .dw _broken
        .db -3, PLAY
        .dw _broken
        .db 5, PLAY
        .dw _broken
        .db 7, PLAY
        .dw _broken
        .db -3, PLAY
        .dw _broken
        .db 5, PLAY
        .dw _broken
        .db 7, PLAY
        .dw _broken
        .db 0, AGAIN
        .dw -
_broken: .db F3, C4, F4, C4, A4, F4, C4, F4, RETURN
_drums:
        .db LONG + 8, REST, STOP

; And the one for playing to: a reel.
Reel:
        .db 6
        .dw _one, _two, _three, _drums
_one:
        .db VOICE + 0, LOUD + 1, LONG + 1
-:      .db PLAY
        .dw _verse
        .db 0, PLAY
        .dw _verse
        .db 0, PLAY
        .dw _chorus
        .db 0, PLAY
        .dw _chorus
        .db 0, AGAIN
        .dw -
_verse:
        .db D5, REST, A4, B4, Cs5, D5, E5, Fs5, G5, Fs5, E5, D5, Cs5, B4, A4, REST
        .db D5, REST, A4, B4, Cs5, D5, E5, Fs5, G5, E5, Cs5, E5, LONG + 2, D5, D5, LONG + 1, RETURN
_chorus:
        .db Fs5, REST, Fs5, G5, A5, Fs5, D5, Fs5, G5, REST, G5, A5, B5, G5, E5, G5
        .db A5, G5, Fs5, E5, D5, Fs5, E5, D5, Cs5, E5, A4, Cs5, LONG + 2, D5, D5, LONG + 1, RETURN
_two:
        .db VOICE + 0, LOUD + 3, LONG + 2
-:      .db D3, A3, D4, A3, G3, D4, A3, E3, D3, A3, D4, A3, G3, A3, D3, A3
        .db D3, A3, D4, A3, G3, D4, A3, E3, D3, A3, D4, A3, G3, A3, D3, D3
        .db D3, A3, D4, A3, G3, B3, G3, B3, Fs3, A3, D3, A3, A3, Cs4, D4, A3
        .db D3, A3, D4, A3, G3, B3, G3, B3, Fs3, A3, D3, A3, A3, Cs4, D4, D3
        .db AGAIN
        .dw -
_three:
        .db VOICE + 3, LOUD + 5, LONG + 1
-:      .db REST, Fs4, REST, A4, REST, Fs4, REST, D4, REST, B3, REST, D4, REST, Cs4, REST, E4
        .db AGAIN
        .dw -
_drums:
        .db LONG + 2
-:      .db KICK, HAT, SNARE, HAT, KICK, KICK, SNARE, HAT, AGAIN
        .dw -
