; Notes: what they're called, and how they're made on each of the sound chips.
; (A low C's C2. The PSG can't go lower than its A2, and plays anything that is an octave up.)


.define C2 0
.define Cs2 1
.define D2 2
.define Ds2 3
.define E2 4
.define F2 5
.define Fs2 6
.define G2 7
.define Gs2 8
.define A2 9
.define As2 10
.define B2 11

.define C3 12
.define Cs3 13
.define D3 14
.define Ds3 15
.define E3 16
.define F3 17
.define Fs3 18
.define G3 19
.define Gs3 20
.define A3 21
.define As3 22
.define B3 23

.define C4 24
.define Cs4 25
.define D4 26
.define Ds4 27
.define E4 28
.define F4 29
.define Fs4 30
.define G4 31
.define Gs4 32
.define A4 33
.define As4 34
.define B4 35

.define C5 36
.define Cs5 37
.define D5 38
.define Ds5 39
.define E5 40
.define F5 41
.define Fs5 42
.define G5 43
.define Gs5 44
.define A5 45
.define As5 46
.define B5 47

.define C6 48
.define Cs6 49
.define D6 50
.define Ds6 51
.define E6 52
.define F6 53
.define Fs6 54
.define G6 55
.define Gs6 56
.define A6 57
.define As6 58
.define B6 59

.define C7 60
.define Cs7 61
.define D7 62
.define Ds7 63
.define E7 64
.define F7 65
.define Fs7 66
.define G7 67
.define Gs7 68
.define A7 69
.define As7 70
.define B7 71

Periods:                        ; the PSG's: how long half a wave is
    .dw 855, 807, 762, 719, 678, 640, 604, 570, 538, 1017, 960, 906
    .dw 855, 807, 762, 719, 679, 641, 605, 571, 539, 508, 480, 453
    .dw 428, 404, 381, 360, 339, 320, 302, 285, 269, 254, 240, 226
    .dw 214, 202, 190, 180, 170, 160, 151, 143, 135, 127, 120, 113
    .dw 107, 101, 95, 90, 85, 80, 76, 71, 67, 64, 60, 57
    .dw 53, 50, 48, 45, 42, 40, 38, 36, 34, 32, 30, 28
Pitches:                        ; the FM chip's, for an octave
    .dw 172, 183, 194, 205, 217, 230, 244, 258, 274, 290, 307, 326
