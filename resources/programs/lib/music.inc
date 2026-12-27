; Tunes, on the PSG or the Master System's FM chip, whichever it has.
;
; A tune's a table of where each of its four parts is: three of notes, and
; one of drums. A part's a list of notes, with these between them:
;
.define REST    $60
.define LONG    $80             ; + how many beats what follows lasts, up to 31
.define VOICE   $A0             ; + which of the Voices it's played on
.define LOUD    $B0             ; + how quiet it is: 0 the loudest, 15 silent
.define PLAY    $C0             ; then where another list is, and how much higher to play it
.define RETURN  $C1             ; ends one of those
.define AGAIN   $C2             ; then where to go on from: for ever
.define STOP    $C3
; A drum's one of these.
.define KICK    0
.define SNARE   1
.define HAT     2

.struct Part
At              dw
Back            dw              ; where to go back to
Up              db
Length          db
Left            db              ; frames until the next note
Voice           db
Quiet           db
Shape           dw              ; how far along its voice's envelope it is
Note            dw              ; what's playing, as the PSG has it
Level           db              ; and how quiet that is
.endst
.define PART    14

.ramsection "Music" slot 3
Parts           instanceof Part 4
Playing         db              ; 0 if there's no tune
Beat            db              ; how many frames there are to one
HasFM           db
Bang            dw              ; the drum's envelope
SoundAt         dw              ; a sound effect, which goes instead of the third part
.ends

; Finds out whether there's an FM chip: its port can be read back, if so.
FindFM:
        ld c, 0
        ld b, 8
-:      ld a, b
        and 1
        out ($F2), a
        ld e, a
        in a, ($F2)
        and 7
        cp e
        jr nz, +
        djnz -
        ld c, 1
+:      ld a, c
        ld (HasFM), a
        or a
        ret z
        ld a, 3                 ; both are heard: sound effects are still the PSG's
        out ($F2), a
        ret

; Starts the tune at HL: how many frames there are to a beat, then where its parts are.
StartMusic:
        di
        ld a, (hl)
        ld (Beat), a
        inc hl
        ld ix, Parts
        ld b, 4
-:      ld a, (hl)
        ld (ix + Part.At), a
        inc hl
        ld a, (hl)
        ld (ix + Part.At + 1), a
        inc hl
        xor a
        ld (ix + Part.Up), a
        ld (ix + Part.Voice), a
        ld (ix + Part.Quiet), a
        inc a
        ld (ix + Part.Length), a
        ld (ix + Part.Left), a
        ld (ix + Part.Level), 15
        ld de, Silence
        ld (ix + Part.Shape), e
        ld (ix + Part.Shape + 1), d
        ld de, PART
        add ix, de
        djnz -
        ld hl, Silence
        ld (Bang), hl
        ld a, 1
        ld (Playing), a
        ei
        jp Quiet
StopMusic:
        xor a
        ld (Playing), a
        ld a, (HasFM)
        or a
        call nz, _allUp
        jp Quiet
_allUp:
        ld b, 3
-:      ld a, b
        add a, $1F
        ld e, 0
        call FM
        djnz -
        ret

; Plays the sound at HL: for each frame, how low it is and how quiet. A quietness of $FF ends it.
PlaySound:
        ld (SoundAt), hl
        ret

; Every frame.
Music:
        ld a, (Playing)
        or a
        jr z, _sound
        ld ix, Parts
        ld b, 0
-:      push bc
        dec (ix + Part.Left)
        call z, _next
        pop bc
        ld a, b
        cp 3
        jr z, +
        push bc
        call ShapeOf
        pop bc
+:      ld de, PART
        add ix, de
        inc b
        ld a, b
        cp 4
        jr nz, -
        ; The drum.
        ld hl, (Bang)
        ld a, (hl)
        inc a
        jr z, _sound
        ld (_bang), a
        ld a, (hl)
        and $0F
        or $F0
        out (PSG), a
        inc hl
        ld (Bang), hl
_sound:
        ld hl, (SoundAt)
        ld a, h
        or a
        ret z
        ld e, (hl)
        inc hl
        ld d, (hl)
        inc hl
        ld a, (hl)
        inc hl
        ld (SoundAt), hl
        cp $FF
        jr nz, +
        ld hl, 0
        ld (SoundAt), hl
        ld a, $DF
        out (PSG), a
        ret
+:      or $D0
        out (PSG), a
        ld a, $C0
        jp PitchOf

.define _bang $DFF8             ; (somewhere to put what nobody needs)

; The next note of a part: B is which.
_next:
        ld l, (ix + Part.At)
        ld h, (ix + Part.At + 1)
_more:
        ld a, (hl)
        inc hl
        cp REST
        jp c, _note
        jp z, _rest
        cp PLAY
        jr z, _play
        cp RETURN
        jr z, _return
        cp AGAIN
        jr z, _again
        cp STOP
        jr z, _stop
        ld c, a
        and $F0
        cp LOUD
        ld a, c
        jr z, _loud
        cp VOICE
        jr nc, _voice
        and $1F                 ; how long
        ld (ix + Part.Length), a
        jr _more
_loud:
        and $0F
        ld (ix + Part.Quiet), a
        jr _more
_voice:
        and $0F
        ld (ix + Part.Voice), a
        jr _more
_play:
        ld e, (hl)
        inc hl
        ld d, (hl)
        inc hl
        ld a, (hl)
        inc hl
        ld (ix + Part.Up), a
        ld (ix + Part.Back), l
        ld (ix + Part.Back + 1), h
        ex de, hl
        jr _more
_return:
        ld l, (ix + Part.Back)
        ld h, (ix + Part.Back + 1)
        jr _more
_again:
        ld a, (hl)
        inc hl
        ld h, (hl)
        ld l, a
        jr _more
_stop:
        dec hl
        ld (ix + Part.Left), 255
        jr _kept
_rest:
        call _time
        ld (ix + Part.Shape), <Silence
        ld (ix + Part.Shape + 1), >Silence
        call _letGo
        jr _kept
_note:
        ld c, a
        call _time
        ld a, b
        cp 3
        jr z, _drum
        ld a, c
        add a, (ix + Part.Up)
        ld c, a
        push hl
        add a, a                ; what the PSG calls it
        ld e, a
        ld d, 0
        ld hl, Periods
        add hl, de
        ld a, (hl)
        ld (ix + Part.Note), a
        inc hl
        ld a, (hl)
        ld (ix + Part.Note + 1), a
        ld a, (ix + Part.Voice)
        add a, a
        ld e, a
        ld hl, Voices
        add hl, de
        ld a, (hl)
        ld (ix + Part.Shape), a
        inc hl
        ld a, (hl)
        ld (ix + Part.Shape + 1), a
        ld a, (HasFM)
        or a
        call nz, _noteFM
        pop hl
_kept:
        ld (ix + Part.At), l
        ld (ix + Part.At + 1), h
        ret
_drum:
        push hl
        ld a, c
        add a, a
        ld e, a
        ld d, 0
        ld hl, Drums
        add hl, de
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld a, (de)
        out (PSG), a
        inc de
        ld (Bang), de
        pop hl
        jr _kept
; Sets how long it is till the next, in frames.
_time:
        ld a, (Beat)
        ld e, a
        ld d, (ix + Part.Length)
        xor a
-:      add a, e
        dec d
        jr nz, -
        ld (ix + Part.Left), a
        ret

_letGo:
        ld a, (HasFM)
        or a
        ret z
        ld a, b
        add a, $20
        ld e, 0
        jp FM

; Note C, for part B, on the FM chip.
_noteFM:
        call _letGo
        ld a, c
        ld d, 2                 ; its octave
-:      cp 12
        jr c, +
        sub 12
        inc d
        jr -
+:      add a, a
        push de
        ld e, a
        ld d, 0
        ld hl, Pitches
        add hl, de
        pop de
        ld a, b
        add a, $10
        ld e, (hl)
        call FM
        inc hl
        ld a, d
        add a, a
        or (hl)
        or $10                  ; down it goes
        ld c, a
        ld hl, FMVoices
        ld a, (ix + Part.Voice)
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld a, (hl)
        rlca
        rlca
        rlca
        rlca
        or (ix + Part.Quiet)
        ld e, a
        ld a, b
        add a, $30
        call FM
        ld e, c
        ld a, b
        add a, $20

; E in the FM chip's register A. It takes a while to.
FM:
        out ($F0), a
        push ix
        pop ix
        ld a, e
        out ($F1), a
        push ix
        pop ix
        push ix
        pop ix
        ret

; Part B's envelope, on the PSG.
ShapeOf:
        ld l, (ix + Part.Shape)
        ld h, (ix + Part.Shape + 1)
        ld a, (hl)
        cp $FF                  ; it stays as it was
        jr z, +
        inc hl
        ld (ix + Part.Shape), l
        ld (ix + Part.Shape + 1), h
        ld (ix + Part.Level), a
+:      ld a, (HasFM)
        or a
        ret nz
        ld a, b
        cp 2                    ; the third gives way to sound effects
        jr nz, +
        ld a, (SoundAt + 1)
        or a
        ret nz
+:      ld a, b
        rrca
        rrca
        rrca
        ld c, a                 ; which voice, in bits 5 and 6
        ld a, (ix + Part.Level)
        and $0F
        add a, (ix + Part.Quiet)
        cp 16
        jr c, +
        ld a, 15
+:      or c
        or $90
        out (PSG), a
        ld e, (ix + Part.Note)
        ld d, (ix + Part.Note + 1)
        ld a, c
        or $80
; DE's how low the voice in A is.
PitchOf:
        ld c, a
        ld a, e
        and $0F
        or c
        out (PSG), a
        ld a, e
        rrca
        rrca
        rrca
        rrca
        and $0F
        ld e, a
        ld a, d
        rlca
        rlca
        rlca
        rlca
        and $30
        or e
        out (PSG), a
        ret

; How quiet each of the PSG's voices is, a frame at a time; and which of the FM chip's goes with it.
Voices:
        .dw Pluck, Hold, Bell, Soft
FMVoices:
        .db 3, 7, 12, 14
Pluck:
        .db 0, 0, 1, 1, 2, 3, 4, 5, 6, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 15, $FF
Hold:
        .db 4, 2, 1, 1, 1, 2, 2, 2, 3, 3, 3, 3, 4, $FF
Bell:
        .db 0, 2, 1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 14, 15, $FF
Soft:
        .db 3, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, $FF
Silence:
        .db 15, $FF
; Drums: what kind of noise, then how quiet.
Drums:
        .dw _kick, _snare, _hat
_kick:
        .db $E6, 1, 3, 6, 10, 13, 15, $FF
_snare:
        .db $E5, 2, 3, 5, 7, 9, 11, 13, 15, $FF
_hat:
        .db $E4, 7, 10, 13, 15, $FF

.include "notes.inc"
