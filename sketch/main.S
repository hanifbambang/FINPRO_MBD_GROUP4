;==============================================================================
; main.S - Patient Mood Tracker Robot (VERIFIED)
; Target : Arduino UNO (ATmega328P)
;
; Berisi rutin hardware low-level yang dipanggil dari sketch.ino (extern "C").
;
; Pin Map:
;   PORTD :
;     PD0 = RXD (UART, jangan diubah DDR-nya)
;     PD1 = TXD (UART, jangan diubah DDR-nya)
;     PD2 = MOOD+   tombol, active-LOW, pullup internal    (D2)
;     PD3 = MOOD-   tombol, active-LOW, pullup internal    (D3)
;     PD4 = OKAY    tombol, active-LOW, pullup internal    (D4)
;     PD5 = HELP    tombol, active-LOW, pullup internal    (D5)
;     PD6 = IR Kiri   output logic gate, active-HIGH hitam (D6)
;     PD7 = IR Tengah output logic gate, active-HIGH hitam (D7)
;
;   PORTB :
;     PB0 = IR Kanan  output logic gate, active-HIGH hitam (D8)
;     PB1 = ENA  PWM motor kiri   OC1A (Timer1)            (D9)
;     PB2 = ENB  PWM motor kanan  OC1B (Timer1)            (D10)
;     PB3 = IN1  arah motor kiri  (L298)                   (D11)
;     PB4 = IN2  arah motor kiri  (L298)                   (D12)
;     PB5 = LED Status (nyala terus)                        (D13)
;
;   PORTC :
;     PC0 = IN3  arah motor kanan (L298)                   (A0)
;     PC1 = IN4  arah motor kanan (L298)                   (A1)
;     PC2 = Buzzer (active-HIGH)                           (A2)
;     PC3 = LED Alarm (active-HIGH)                        (A3)
;     PC4 = SDA  I2C LCD  -- dikelola Wire library         (A4)
;     PC5 = SCL  I2C LCD  -- dikelola Wire library         (A5)
;
; CATATAN IR POLARITY:
;   Kode ini menggunakan sbrc (skip if bit CLEAR = 0).
;   Artinya: pin HIGH  -> garis HITAM terdeteksi (active-HIGH).
;   Jika logic gate di Proteus kamu memberikan output LOW saat hitam,
;   ganti ketiga 'sbrc' di read_ir_sensors menjadi 'sbrs'.
;
; CATATAN I2C (PC4/PC5):
;   hw_init() TIDAK menyentuh bit PC4 dan PC5 sama sekali.
;   Bit-bit tersebut sepenuhnya dikelola oleh Wire library Arduino.
;   set_buzzer dan set_alarm_led juga hanya menyentuh PC2/PC3
;   via read-modify-write, sehingga aman.
;==============================================================================

#define __SFR_OFFSET 0x00
#include <avr/io.h>

.section .text

;------------------------------------------------------------------------------
; void hw_init(void)
;   - Atur DDR semua port
;   - Aktifkan pullup pada tombol (PD2..PD5)
;   - Inisialisasi Timer1 Fast PWM 8-bit, non-inverting OC1A/OC1B, prescaler /8
;   - Set OCR1A = OCR1B = 0 (motor mati saat boot)
;   - TIDAK menyentuh PC4/PC5 (I2C Wire library yang urus)
;------------------------------------------------------------------------------
.global hw_init
hw_init:
    ;------------------------------------------------------------------
    ; DDRD: jaga PD0 & PD1 (UART), set PD2..PD7 sebagai INPUT
    ;------------------------------------------------------------------
    in   r24, _SFR_IO_ADDR(DDRD)
    andi r24, 0x03              ; hanya pertahankan bit PD0, PD1
    out  _SFR_IO_ADDR(DDRD), r24

    ; Aktifkan pullup tombol PD2..PD5 (PD6/PD7 = IR, tidak perlu pullup)
    ; 0x3C = 0011 1100 -> bit 2,3,4,5
    in   r24, _SFR_IO_ADDR(PORTD)
    ori  r24, 0x3C
    out  _SFR_IO_ADDR(PORTD), r24

    ;------------------------------------------------------------------
    ; DDRB: PB0 = input (IR Kanan), PB1..PB5 = output
    ; 0x3E = 0011 1110
    ;------------------------------------------------------------------
    ldi  r24, 0x3E
    out  _SFR_IO_ADDR(DDRB), r24
    ; PORTB = 0: motor pin LOW, LED Status OFF (diset ON di .ino)
    ldi  r24, 0x00
    out  _SFR_IO_ADDR(PORTB), r24

    ;------------------------------------------------------------------
    ; DDRC: PC0..PC3 = output, PC4/PC5 dibiarkan (Wire yang atur)
    ; Pakai read-modify-write agar tidak mengganggu pin lain
    ;------------------------------------------------------------------
    in   r24, _SFR_IO_ADDR(DDRC)
    andi r24, 0xF0              ; clear bit 3:0
    ori  r24, 0x0F              ; set  bit 3:0 sebagai output
    out  _SFR_IO_ADDR(DDRC), r24

    ; PORTC bit 3:0 = 0 (motor berhenti, buzzer off, alarm off)
    ; bit 7:4 dibiarkan apa adanya (termasuk PC4/PC5 untuk Wire)
    in   r24, _SFR_IO_ADDR(PORTC)
    andi r24, 0xF0              ; clear hanya PC0..PC3
    out  _SFR_IO_ADDR(PORTC), r24

    ;------------------------------------------------------------------
    ; Timer1: Fast PWM 8-bit (Mode 5), non-inverting OC1A & OC1B
    ;   TCCR1A = COM1A1|COM1B1|WGM10 = 1010 0001 = 0xA1
    ;   TCCR1B = WGM12|CS11          = 0000 1010 = 0x0A  (prescaler /8)
    ; OC1A = PB1 (ENA motor kiri), OC1B = PB2 (ENB motor kanan)
    ;------------------------------------------------------------------
    ldi  r24, 0xA1
    sts  TCCR1A, r24
    ldi  r24, 0x0A
    sts  TCCR1B, r24

    ; OCR1A = OCR1B = 0 -> duty cycle 0% -> motor mati
    ldi  r24, 0
    sts  OCR1AH, r24
    sts  OCR1AL, r24
    sts  OCR1BH, r24
    sts  OCR1BL, r24

    ret


;------------------------------------------------------------------------------
; uint8_t read_ir_sensors(void)
;   Return: bit0 = Kiri, bit1 = Tengah, bit2 = Kanan
;   Bit = 1 berarti garis HITAM terdeteksi (active-HIGH dari logic gate).
;
;   sbrc r25, N  = "Skip if Bit N is Cleared (0)"
;   -> jika pin HIGH (hitam)  : TIDAK skip -> ori -> bit di-set = 1
;   -> jika pin LOW  (putih)  : skip       -> bit tetap 0
;
;   Jika logic gate kamu active-LOW (LOW = hitam),
;   ganti semua 'sbrc' di sini menjadi 'sbrs'.
;------------------------------------------------------------------------------
.global read_ir_sensors
read_ir_sensors:
    clr  r24                    ; hasil = 0

    in   r25, _SFR_IO_ADDR(PIND)
    sbrc r25, 6                 ; IR Kiri   = PD6 (skip jika LOW/putih)
    ori  r24, 0x01              ; PD6 HIGH (hitam) -> set bit 0
    sbrc r25, 7                 ; IR Tengah = PD7
    ori  r24, 0x02              ; PD7 HIGH (hitam) -> set bit 1

    in   r25, _SFR_IO_ADDR(PINB)
    sbrc r25, 0                 ; IR Kanan  = PB0
    ori  r24, 0x04              ; PB0 HIGH (hitam) -> set bit 2

    ret


;------------------------------------------------------------------------------
; uint8_t read_buttons(void)
;   Return: bit0=MOOD+, bit1=MOOD-, bit2=OKAY, bit3=HELP
;   Tombol active-LOW (pullup internal).
;   sbrs = Skip if Bit is Set
;   -> pin HIGH (tidak ditekan) : skip -> bit tetap 0
;   -> pin LOW  (ditekan)       : TIDAK skip -> ori -> bit = 1
;------------------------------------------------------------------------------
.global read_buttons
read_buttons:
    clr  r24
    in   r25, _SFR_IO_ADDR(PIND)

    sbrs r25, 2                 ; MOOD+ = PD2 (skip jika HIGH = tidak ditekan)
    ori  r24, 0x01              ; ditekan -> set bit 0
    sbrs r25, 3                 ; MOOD- = PD3
    ori  r24, 0x02
    sbrs r25, 4                 ; OKAY  = PD4
    ori  r24, 0x04
    sbrs r25, 5                 ; HELP  = PD5
    ori  r24, 0x08

    ret


;------------------------------------------------------------------------------
; void motor_drive(uint8_t left_speed, uint8_t left_dir,
;                  uint8_t right_speed, uint8_t right_dir)
;
; AVR-GCC ABI (argumen uint8_t berurutan):
;   r24 = left_speed  (0-255)
;   r22 = left_dir    (FWD=1, REV=0)
;   r20 = right_speed (0-255)
;   r18 = right_dir   (FWD=1, REV=0)
;
; L298 pin map:
;   Motor kiri : IN1=PB3, IN2=PB4
;     Maju  : IN1=1, IN2=0  (ori PB3, clear PB4)
;     Mundur: IN1=0, IN2=1  (clear PB3, ori PB4)
;   Motor kanan: IN3=PC0, IN4=PC1
;     Maju  : IN3=1, IN4=0  (ori PC0, clear PC1)
;     Mundur: IN3=0, IN4=1  (clear PC0, ori PC1)
;   PWM: OCR1AL = ENA (kiri), OCR1BL = ENB (kanan)
;
; Read-modify-write pada PORTB dan PORTC menjaga bit lain (termasuk PC4/PC5 I2C).
;------------------------------------------------------------------------------
.global motor_drive
motor_drive:
    mov  r19, r24               ; r19 = left_speed  (simpan sebelum r24 dipakai lagi)
    mov  r21, r20               ; r21 = right_speed

    ;------------------------------------------------------------------
    ; Arah motor KIRI (IN1=PB3, IN2=PB4)
    ;------------------------------------------------------------------
    in   r25, _SFR_IO_ADDR(PORTB)
    andi r25, 0xE7              ; clear PB3 (bit3) dan PB4 (bit4): 1110 0111
    cpi  r22, 1
    brne motor_left_rev
    ori  r25, 0x08              ; IN1=1, IN2=0 -> MAJU  (bit3 set)
    rjmp motor_left_done
motor_left_rev:
    ori  r25, 0x10              ; IN1=0, IN2=1 -> MUNDUR (bit4 set)
motor_left_done:
    out  _SFR_IO_ADDR(PORTB), r25

    ;------------------------------------------------------------------
    ; Arah motor KANAN (IN3=PC0, IN4=PC1)
    ; Hanya ubah bit 0 dan 1, bit lain (termasuk PC4/PC5 I2C) aman.
    ;------------------------------------------------------------------
    in   r25, _SFR_IO_ADDR(PORTC)
    andi r25, 0xFC              ; clear PC0 dan PC1: 1111 1100
    cpi  r18, 1
    brne motor_right_rev
    ori  r25, 0x01              ; IN3=1, IN4=0 -> MAJU  (bit0 set)
    rjmp motor_right_done
motor_right_rev:
    ori  r25, 0x02              ; IN3=0, IN4=1 -> MUNDUR (bit1 set)
motor_right_done:
    out  _SFR_IO_ADDR(PORTC), r25

    ;------------------------------------------------------------------
    ; Duty cycle PWM (8-bit, high byte selalu 0)
    ;------------------------------------------------------------------
    ldi  r25, 0
    sts  OCR1AH, r25
    sts  OCR1AL, r19            ; ENA = left_speed
    sts  OCR1BH, r25
    sts  OCR1BL, r21            ; ENB = right_speed

    ret


;------------------------------------------------------------------------------
; void set_buzzer(uint8_t state)
;   state: 1=ON, 0=OFF  ->  PC2
;   Read-modify-write: bit PC4/PC5 (I2C) tidak tersentuh.
;------------------------------------------------------------------------------
.global set_buzzer
set_buzzer:
    in   r25, _SFR_IO_ADDR(PORTC)
    cpi  r24, 0
    breq bz_off
    ori  r25, 0x04              ; set PC2 -> buzzer ON
    rjmp bz_done
bz_off:
    andi r25, 0xFB              ; clear PC2 (1111 1011) -> buzzer OFF
bz_done:
    out  _SFR_IO_ADDR(PORTC), r25
    ret


;------------------------------------------------------------------------------
; void set_status_led(uint8_t state)
;   state: 1=ON, 0=OFF  ->  PB5 (D13)
;------------------------------------------------------------------------------
.global set_status_led
set_status_led:
    in   r25, _SFR_IO_ADDR(PORTB)
    cpi  r24, 0
    breq st_off
    ori  r25, 0x20              ; set PB5 (0010 0000) -> LED ON
    rjmp st_done
st_off:
    andi r25, 0xDF              ; clear PB5 (1101 1111) -> LED OFF
st_done:
    out  _SFR_IO_ADDR(PORTB), r25
    ret


;------------------------------------------------------------------------------
; void set_alarm_led(uint8_t state)
;   state: 1=ON, 0=OFF  ->  PC3
;   Read-modify-write: bit PC4/PC5 (I2C) tidak tersentuh.
;------------------------------------------------------------------------------
.global set_alarm_led
set_alarm_led:
    in   r25, _SFR_IO_ADDR(PORTC)
    cpi  r24, 0
    breq al_off
    ori  r25, 0x08              ; set PC3 (0000 1000) -> alarm ON
    rjmp al_done
al_off:
    andi r25, 0xF7              ; clear PC3 (1111 0111) -> alarm OFF
al_done:
    out  _SFR_IO_ADDR(PORTC), r25
    ret

.end
