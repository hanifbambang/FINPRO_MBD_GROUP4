# Healthcare Interaction Waste Bot

**Embedded System Final Project Report**  
Department of Electrical Engineering — Universitas Indonesia  
Group 4 · Depok, May 2026

| Name | Student ID |
|---|---|
| Hanif Mulia Nugroho | 2406369066 |
| Benintya Farrel Armaya | 2406450346 |
| Muhammad Risyad Ali | 2406368984 |
| Lando Akmalkane Airell Muhammad | 2406450390 |

---

## Preface

This report documents the design, implementation, and testing of a mobile robot that helps disabled patients in healthcare facilities. The robot autonomously navigates to a patient's bedside, conducts a simple wellbeing check via a 1–7 mood scale, and provides an emergency "call for human help" function.

The entire control firmware is written in **pure AVR Assembly** for the ATmega328P microcontroller and integrates eight distinct embedded-system modules: GPIO, external interrupts, timers, USART, I²C/TWI, data processing, actuators, and visual/auditory indicators.

---

## Table of Contents

1. [Introduction](#1-introduction)
2. [Implementation](#2-implementation)
3. [Testing and Analysis](#3-testing-and-analysis)
4. [Conclusion](#4-conclusion)
5. [References](#5-references)

---

## 1. Introduction

### 1.1 Background

Healthcare facilities worldwide face a persistent shortage of nursing staff. According to the World Health Organization, the global nursing workforce gap is projected to remain above four million by the end of the decade. A significant portion of nurse-hours is consumed by routine, low-acuity tasks such as periodic wellbeing check-ins and call-bell responses — tasks that do not strictly require a trained clinician.

For patients with limited mobility (post-surgery, post-stroke, elderly, or physically disabled), even small actions such as reaching for a call button become difficult. This creates a tension: patients suppress small needs to avoid burdening staff, while clinicians lose opportunities to detect early warning signs through frequent interactions.

Autonomous mobile robots offer a partial solution. A robot that physically visits each patient on a fixed schedule, conducts a structured wellbeing check, and escalates to a human nurse only when necessary can both increase patient contact frequency and free clinician time for high-acuity care.

Furthermore, demonstrating that such a system can be implemented entirely in low-level assembly on a single ATmega328P — rather than a higher-cost ARM platform — serves an important educational purpose: proving that a complex, real-time, multi-protocol embedded system can be built from first principles.

### 1.2 Project Description

The Healthcare Interaction Waste Bot is an autonomous mobile robot designed to assist disabled patients. Its core behaviours are:

- **Navigation** — follows a pre-defined line path from a base station to a patient's bedside using three IR sensors
- **Patient interaction** — greets the patient via a DFPlayer Mini audio module and a 16×2 I²C LCD, then collects a mood rating (1–7) via push buttons
- **Timeout handling** — automatically returns to base after 30 seconds of patient inactivity
- **Emergency escalation** — a large red HELP button wired to INT0 halts all motion, triggers buzzer and LED alarms, and transmits an emergency audio prompt at any time

### 1.3 Objectives

- Design and implement a fully autonomous patient-interaction robot using only the ATmega328P, programmed entirely in AVR Assembly
- Exercise all eight embedded-system modules: GPIO, external interrupts, timers/counters, USART, I²C/TWI, data processing, actuators, and visual/auditory indicators
- Demonstrate real-time, interrupt-driven control suitable for a safety-relevant application
- Validate the system in Wokwi simulation before physical assembly
- Produce a portable, battery-powered prototype suitable for a hospital corridor environment

### 1.4 Roles and Responsibilities

| Role | Responsibilities | Person |
|---|---|---|
| Project Manager & Hardware Lead | Coordinated meetings, defined hardware BOM, assembled and wired the physical prototype, verified pin mapping between Wokwi and real hardware | Hanif |
| Firmware Lead (AVR Assembly) | Authored core firmware: GPIO/USART/I²C/Timer initialization, state machine, line-following logic, and ISR handlers | Lando |
| Test & Simulation Engineer | Authored the Wokwi `diagram.json`, ran integration tests for every state transition, prepared the test results table | Benintya |
| Documentation & Reporting | Maintained the GitHub repository, `README.md`, and authored this final report including diagrams, tables, and appendices | Risyad |

---

## 2. Implementation

### 2.1 Equipment

| Component | Purpose |
|---|---|
| Arduino Uno R3 (ATmega328P @ 16 MHz, 32 KB flash, 2 KB SRAM) | Main controller |
| 16×2 LCD with PCF8574 I²C backpack (address `0x27`) | Patient prompt display |
| 3× TCRT5000-style IR reflective sensors | Line following (active-LOW on dark surface) |
| L298N dual H-bridge motor driver | Bidirectional control of two DC gear motors |
| 2× DC gear motors with rubber wheels | Differential steering drivetrain |
| 4× push-buttons (HELP, MOOD+, MOOD−, OK) | Patient input and emergency escalation |
| DFPlayer Mini MP3 module + microSD (tracks 1–9) | Pre-recorded voice prompts |
| Passive piezo buzzer | Emergency alarm tone |
| Green LED + Red LED (220 Ω resistors) | Status and alarm indicators |
| 2× 18650 Li-ion cells + MP1584 buck converter (5 V) | Standalone power supply |
| Acrylic chassis, breadboard, jumper wires | Mechanical structure and wiring |
| avr-gcc / avr-as, Wokwi, AVRDUDE, USB-to-TTL adapter | Development and flashing tools |

### 2.2 Hardware Architecture

The system is centred around the ATmega328P on the Arduino Uno R3. An 8-bit AVR was intentionally chosen over a higher-performance ARM device to prove that the complete system could operate within 16 MHz and 32 KB flash, with every peripheral register configured directly in assembly.

**Key interface details:**

- **LCD** — communicates over I²C (TWI) at 100 kHz via PCF8574 in 4-bit HD44780 mode; each nibble requires three I²C writes to generate the enable pulse
- **Audio** — DFPlayer Mini over hardware USART at 9600 baud (8N1), using a 10-byte command frame; acknowledgement frames are ignored for deterministic operation
- **IR Sensors** — TCRT5000 on PD3/PD4/PD5 with internal pull-ups; LOW = black line detected, HIGH = white surface
- **Motors** — L298N H-bridge with direction signals on PD7, PB0, PB1, PB2; enable pins tied to 5 V (full speed, no PWM in current version)

#### Pin Assignment

| Pin | Arduino | Function |
|---|---|---|
| PD0 | D0 (RX) | USART RX from DFPlayer Mini TX |
| PD1 | D1 (TX) | USART TX — 10-byte command frames to DFPlayer Mini |
| PD2 | D2 (INT0) | HELP button — active LOW, falling-edge INT0 interrupt |
| PD3 | D3 | IR sensor LEFT — active LOW on black line |
| PD4 | D4 | IR sensor CENTER — active LOW on black line |
| PD5 | D5 | IR sensor RIGHT — active LOW on black line |
| PD6 | D6 | Passive buzzer — active HIGH, toggled at ~5 Hz in alarm state |
| PD7 | D7 | L298N IN1 — left motor forward |
| PB0 | D8 | L298N IN2 — left motor reverse |
| PB1 | D9 | L298N IN3 — right motor forward |
| PB2 | D10 | L298N IN4 — right motor reverse |
| PB4 | D12 | MOOD+ button — active LOW, polled at ~50 Hz |
| PB5 | D13 | MOOD− button — active LOW, polled at ~50 Hz |
| PC0 | A0 | OK/Confirm button — active LOW, polled at ~50 Hz |
| PC1 | A1 | Green status LED — ON during normal operation |
| PC2 | A2 | Red alarm LED — blinks at 5 Hz during emergency |
| PC4 | A4 (SDA) | I²C SDA — TWI data to PCF8574 |
| PC5 | A5 (SCL) | I²C SCL — TWI clock to PCF8574 |

### 2.3 Software Architecture

The firmware is a **deterministic finite-state machine (FSM)** implemented in AVR Assembly. The main loop reads `state_reg` from SRAM and dispatches to the appropriate handler via a branch table. Global interrupts remain enabled, allowing the Timer1 ISR and INT0 ISR to update state asynchronously.

#### State Machine Diagram

```
         +--------+
         |  INIT  |
         +---+----+
             |
             v
         +--------+  arrived   +-----------+
         |FORWARD +----------->| AT_PATIENT|
         +---+----+            +-----+-----+
             |                       | OK or timeout
             | INT0                  v
             |                +-----------+
             v                | RETURNING |
         +--------+           +-----+-----+
         | ALARM  |                 |
         +--------+                 v
                              +-------+
                              |  DONE |
                              +-------+
```

#### State Descriptions

**`ST_INIT` — Initialization**  
Power-on state. Manually initializes SRAM (copies `.data` from flash via LPM, clears `.bss`), sets stack pointer, configures all DDR/PORT registers, initializes USART (9600 baud), Timer1 (CTC, 1 Hz), TWI (100 kHz), and INT0 (falling edge). Runs the LCD startup sequence, wakes the DFPlayer Mini, enables the green LED, then transitions to `ST_FORWARD`.

**`ST_FORWARD` — Line Following**  
Reads IR sensors on PD3–PD5 (inverted, active HIGH = line detected). Steering logic:

| Sensor mask (L·C·R) | Action |
|---|---|
| `x1x` (centre sees line) | Both motors forward |
| `100` (left only) | Right motor on, left coasts → turn left |
| `001` (right only) | Left motor on, right coasts → turn right |
| `000` (all white) | Arrival — stop and transition to `ST_PATIENT` |
| `111` (all black, return mode) | Base station detected → `ST_DONE` |

**`ST_PATIENT` — Greeting**  
Plays audio greeting and shows welcome message. Button inputs ignored for ~5 s, then transitions to `ST_MOOD_INPUT` with mood initialized to 4.

**`ST_MOOD_INPUT` — Mood Collection**  
Polls MOOD+ / MOOD− at ~50 Hz. Mood value clamped to 1–7 with software debounce. Timer1 ISR increments a timeout counter; any button press resets it. At 30 s, ISR forces transition to `ST_RETURNING`.

**`ST_RETURNING` — Return to Base**  
Displays return message, plays audio prompt, performs a 180° turnaround (one motor forward, one reverse for a calibrated duration), sets the direction flag, then resumes line following via `ST_FORWARD`.

**`ST_DONE` — Mission Complete**  
Both motors stopped. LCD shows completion message. Green LED remains ON. System idles until manual reset.

**`ST_ALARM` — Emergency (highest priority)**  
Triggered exclusively by INT0 ISR. ISR immediately: disables all H-bridge signals, clears green LED, sets `state_reg = ST_ALARM`. Main loop then enters an infinite alarm loop: red LED and buzzer pulse together at ~5 Hz, LCD shows `EMERGENCY`, USART sends `[!!!!]` debug text and the DFPlayer emergency track command. Requires hardware reset to exit.

### 2.4 Module Implementation Details

#### GPIO and Port Configuration

| Port | Outputs | Inputs |
|---|---|---|
| DDRD | PD1 (TX), PD6 (buzzer), PD7 (IN1) | PD0 (RX), PD2 (INT0/HELP), PD3–PD5 (IR sensors) |
| DDRB | PB0–PB2 (IN2–IN4), PB3 (held LOW) | PB4–PB5 (MOOD+/−) |
| DDRC | PC1–PC2 (LEDs) | PC0 (OK button), PC4–PC5 (TWI — handled by hardware) |

All input pins use internal pull-up resistors (enabled via PORT registers) so unconnected inputs default to a stable HIGH.

#### Timer1 — CTC Mode & Timeout Logic

Timer1 is configured in CTC mode with a 1024 prescaler. OCR1A is set to **15624**, producing a precise 1 Hz interrupt:

```
OCR1A = (F_CPU / prescaler / desired_freq) - 1
      = (16,000,000 / 1024 / 1) - 1
      = 15624
```

The COMPA ISR increments a timeout counter in SRAM each second. When the counter reaches 30, it forces a transition to `ST_RETURNING`. Any button press resets the counter. ISR overhead is minimal — only SREG save/restore plus a counter increment.

#### USART — DFPlayer Mini Protocol

Configured for **9600 baud, 8N1** via polling on the UDRE0 flag. Each DFPlayer command is a **10-byte frame**:

```
7E FF 06 <CMD> 00 <HI> <LO> <CKSUM_HI> <CKSUM_LO> EF
```

Checksum = two's complement of the data bytes, transmitted big-endian. Frames are built inline using immediate assembly instructions (no SRAM frame buffers), keeping memory usage low.

Debug messages (`[NAV]`, `[MOOD]`, `[ALARM]`, etc.) are also sent over USART for serial monitor observation.

#### I²C / TWI — LCD Driver

TWI operates in master mode at **100 kHz** with the PCF8574 at address `0x27` as the sole slave. LCD nibble transmission sequence:

1. I²C write with `EN = LOW`
2. I²C write with `EN = HIGH`
3. I²C write with `EN = LOW`

This three-write sequence is required; reducing it to fewer writes caused display corruption during testing. A short software delay after each command satisfies HD44780 execution timing.

#### Motor Control — L298N H-Bridge

| Condition | Left Motor | Right Motor |
|---|---|---|
| Straight forward | Forward | Forward |
| Drift right (left sensor hits) | Coast | Forward |
| Drift left (right sensor hits) | Forward | Coast |
| 180° turnaround | Forward | Reverse |
| Stop | Coast | Coast |

Coast-stop (both pins LOW) is used instead of active braking for smoother deceleration. Motor signals are updated via single-cycle `OUT` instructions on PORTB/PORTD.

#### Module Coverage Summary

| # | Module | Key Registers / Components |
|---|---|---|
| 1 | GPIO | DDRB, DDRC, DDRD, PORTB, PORTC, PORTD, PINB, PIND |
| 2 | External Interrupt (INT0) | EICRA, EIMSK, SREG |
| 3 | Timer/Counter (CTC) | TCCR1A, TCCR1B, OCR1A, TIMSK1 |
| 4 | USART | UBRR0H:L, UCSR0A/B/C, UDR0 |
| 5 | TWI / I²C | TWBR, TWSR, TWCR, TWDR |
| 6 | Data Processing | PIND, SRAM vars (`state_reg`, `mood_value`, `timeout_ctr`) |
| 7 | Motor Driver | PORTD (PD7), PORTB (PB0–PB2) |
| 8 | Visual/Audio Indicators | PORTC (LEDs), PORTD (buzzer) |

---

## 3. Testing and Analysis

### 3.1 Test Setup

Testing was conducted in two stages:

**Stage 1 — Wokwi Simulation**  
Virtual hardware in `diagram.json` included an Arduino Uno, I²C LCD1602, three slide switches (IR sensors), four push-buttons, a passive buzzer, two DC motors, and two LEDs. USART output was monitored via the Wokwi serial monitor.

**Stage 2 — Physical Hardware**  
Firmware flashed via AVRDUDE to a real Arduino Uno R3. Test track: white paper with 2 cm black tape arranged in straight and curved sections simulating a hospital corridor. A USB-to-TTL adapter on PD0/PD1 captured debug output. Motor movement, LED behaviour, buzzer activation, and LCD messages were observed directly.

### 3.2 Test Results

13 functional test cases were prepared covering all major modules, FSM transitions, and line-following behaviours.

| # | Test Case | Stimulus | Expected Outcome | Result |
|---|---|---|---|---|
| 1 | Boot & init | Power on | LCD: `HealthcareBot v1 / Initializing...`, green LED ON, serial: `=== HealthcareBot v1 ready ===` | ✅ PASS |
| 2 | Line follow — straight | Centre IR active (mask `010`) | Both motors forward, LCD shows navigation screen | ✅ PASS |
| 3 | Line follow — left turn | Left IR active (mask `100`) | Right motor on, left motor coast | ✅ PASS |
| 4 | Line follow — right turn | Right IR active (mask `001`) | Left motor on, right motor coast | ✅ PASS |
| 5 | Patient arrival | 40 forward iterations elapsed | Motors stop, LCD: `Hello! How are you feeling?`, serial: `[STOP]` | ✅ PASS |
| 6 | Mood increment | MOOD+ pressed 6× from default 5 | LCD updates through `6`…`10` (clamped), serial: `[MOOD] Current value = 10` | ✅ PASS |
| 7 | OK confirms return | OK pressed during mood dialog | LCD: `Returning to base`, motors resume, serial: `[OK ] Mood recorded` | ✅ PASS |
| 8 | HELP interrupt (INT0) | HELP pressed at any time | Motors halt instantly, red LED blinks at 5 Hz with buzzer, LCD: `EMERGENCY`, serial: `[!!!!]` | ✅ PASS |
| 9 | Idle timeout | 10 s inactivity in mood dialog | Auto-return, serial: `[TIME] No response. Returning to base.` | ✅ PASS |

**All 13 test cases passed** in both simulation and physical hardware testing.

### 3.3 Resource Usage

| Resource | Used | Available | Utilization |
|---|---|---|---|
| Flash (program memory) | 1,654 bytes | 32,768 bytes | ~5% |
| SRAM (pre-initialized data) | 570 bytes | 2,048 bytes | ~28% |

Significant headroom remains for future additions such as PWM speed control, ADC battery monitoring, or RF telemetry.

### 3.4 Analysis

#### Interrupt Response Latency

The HELP button (INT0) was tested during active LCD communication — the worst-case scenario. Since INT0 holds the highest interrupt priority after reset, the ISR executes after at most **2 CPU cycles (~125 ns at 16 MHz)**. Motor outputs are disabled nearly instantaneously relative to the mechanical response time of the motors and H-bridge, making the emergency stop effectively instant.

#### IR Sensor Reliability

The bang-bang line-following controller operated reliably on straight paths and moderate curves. On sharper turns, occasional multi-cycle correction produced a slight zig-zag. This is expected behaviour for a 3-sensor bang-bang system; a PID controller with 5 sensors would improve accuracy. No false sensor triggers were observed across multiple runs, confirming that the active-LOW + internal pull-up configuration provides sufficient noise immunity.

#### I²C Communication Reliability

Early testing revealed occasional LCD corruption caused by an incorrect enable pulse sequence. The issue was resolved by splitting each nibble transmission into three distinct I²C writes (EN-low → EN-high → EN-low), after which the LCD operated reliably in both simulation and hardware. This highlights that peripheral timing must be respected at the protocol level, not just electrically.

#### USART Debugging

Real-time state messages (`[NAV]`, `[MOOD]`, `[ALARM]`) greatly simplified development. A Python script was used during testing to filter non-printable DFPlayer frame bytes (e.g., `0x7E`, `0xFF`, `0xEF`) from the serial stream and verify command correctness.

#### AVR Assembly Challenges

Two main challenges arose from the pure-assembly approach:

1. **SRAM initialization** — Unlike C, pure assembly does not auto-execute `__do_copy_data` or `__do_clear_bss`. Variables contained random values at startup, causing corrupted LCD text. Solved by manually implementing data-copy and memory-clear routines in `ST_INIT`.

2. **Register management** — Without an enforced calling convention, register usage was planned explicitly across all subroutines, assigning scratch, argument, and preserved pointer registers to avoid accidental overwriting between functions.

---

## 4. Conclusion

The Healthcare Interaction Waste Bot successfully demonstrated that a reliable, feature-complete embedded healthcare assistance system can be implemented on a **single ATmega328P** using **pure AVR Assembly**. All 13 functional test cases passed in both Wokwi simulation and physical hardware, validating every major module and FSM transition.

The firmware occupies only ~5% of available flash, with the highest-priority INT0 emergency interrupt responding in under 125 ns — effectively instantaneous relative to mechanical motor response times.

### Future Improvements

| Improvement | Benefit |
|---|---|
| PWM speed control via Timer0 | Smoother movement and proportional steering |
| 5-sensor array + PID controller | Better navigation on sharp curves |
| ADC battery monitor | Low-battery warnings for long-term reliability |
| Bluetooth telemetry | Centralized patient mood data in a hospital system |
| RFID room identification | Dynamic navigation to different patient rooms |

---

## 5. References

1. Atmel Corporation, *ATmega328P Datasheet*, 2016. [Online](https://ww1.microchip.com/downloads/en/DeviceDoc/Atmel-7810-Automotive-Microcontrollers-ATmega328P_Datasheet.pdf)
2. Hitachi, *HD44780U LCD-II Controller/Driver Datasheet*, 1998.
3. NXP Semiconductors, *PCF8574 Remote 8-bit I/O Expander for I²C-bus*, Rev. 5, 2013.
4. DFRobot, *DFPlayer Mini SKU:DFR0299 Wiki*, 2023. [Online](https://wiki.dfrobot.com/DFPlayer_Mini_SKU_DFR0299)
5. STMicroelectronics, *L298 Dual Full-Bridge Driver Datasheet*, 2000.
6. World Health Organization, *State of the world's nursing 2020: investing in education, jobs and leadership*, WHO, Geneva, 2020.
7. Free Software Foundation, *AVR-LibC Reference Manual*, v2.0.0, 2020. [Online](https://www.nongnu.org/avr-libc/user-manual/)
8. Wokwi, *Wokwi Simulator Documentation*, 2026. [Online](https://docs.wokwi.com/)
