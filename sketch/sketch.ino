#include <Wire.h>
#include <LiquidCrystal_I2C.h>

#define LCD_I2C_ADDR 0x27

LiquidCrystal_I2C lcd(LCD_I2C_ADDR, 16, 2);

extern "C" {
  void    hw_init(void);
  uint8_t read_ir_sensors(void);
  uint8_t read_buttons(void);
  void    motor_drive(uint8_t left_spd,  uint8_t left_dir,
                      uint8_t right_spd, uint8_t right_dir);
  void    set_buzzer(uint8_t state);
  void    set_status_led(uint8_t state);
  void    set_alarm_led(uint8_t state);
}

// IR bits (1 = garis HITAM terdeteksi)
#define IR_LEFT    0x01
#define IR_CENTER  0x02
#define IR_RIGHT   0x04
#define IR_ALL     0x07

// Button bits (1 = tombol ditekan)
#define BTN_PLUS   0x01
#define BTN_MINUS  0x02
#define BTN_OKAY   0x04
#define BTN_HELP   0x08

// Arah motor
#define FWD  1
#define REV  0

// Kecepatan motor (0-255 PWM duty)
#define SPD_STRAIGHT  180
#define SPD_FAST      210
#define SPD_SLOW      110
#define SPD_TURN      200

enum State {
  S_GO_TO_PATIENT,
  S_ASK_MOOD,
  S_MOOD_INPUT,
  S_RETURN_TO_BASE,
  S_AT_BASE,
  S_EMERGENCY
};

State    state      = S_GO_TO_PATIENT;
State    prevState  = S_GO_TO_PATIENT;
uint8_t  mood       = 4;
uint8_t  savedMood  = 0;

unsigned long stateEnter = 0;
unsigned long lastInput  = 0;
unsigned long lastBlink  = 0;
unsigned long lastAnim   = 0;
uint8_t       animDots   = 0;
bool          blinkOn    = false;

uint8_t prevBtn = 0;

// =========================================================================
// Helper LCD: tulis string ke baris (16 karakter, dipadding spasi)
// FIX: tidak pakai lcd.clear() agar tidak ada flicker dan lebih cepat
// =========================================================================
static void lcdWriteLine(uint8_t row, const char* txt) {
  lcd.setCursor(0, row);
  uint8_t i = 0;
  while (txt[i] && i < 16) {
    lcd.write(txt[i]);
    i++;
  }
  // Padding sisa kolom dengan spasi supaya karakter lama tertimpa
  while (i < 16) {
    lcd.write(' ');
    i++;
  }
}

// Tulis 2 baris sekaligus + mirror Serial
void lcdWrite(const char* l1, const char* l2 = "") {
  lcdWriteLine(0, l1);
  lcdWriteLine(1, l2);
  Serial.print(F("[LCD] "));
  Serial.print(l1);
  if (l2[0]) { Serial.print(F(" | ")); Serial.print(l2); }
  Serial.println();
}

// Animasi "Going to patient..." (dot 0-3, update hanya bagian dot)
void lcdGoingToPatient(uint8_t dots) {
  // Baris 0 tetap, baris 1 = "patient" + dots
  lcdWriteLine(0, "Going to");
  // Bangun string baris 1 secara manual
  char buf[17] = "patient         "; // 16 char + null
  for (uint8_t i = 7; i < 7 + dots && i < 16; i++) buf[i] = '.';
  lcdWriteLine(1, buf);
}

void lcdMood(uint8_t m) {
  lcdWriteLine(0, "Mood:");
  char buf[17];
  buf[0] = ' ';
  buf[1] = (char)('0' + m);   // m adalah 1-7 (satu digit)
  buf[2] = ' ';
  buf[3] = '/';
  buf[4] = ' ';
  buf[5] = '7';
  buf[6] = '\0';
  lcdWriteLine(1, buf);

  Serial.print(F("[LCD] Mood: "));
  Serial.print(m);
  Serial.println(F(" / 7"));
}

void stopMotors() {
  motor_drive(0, FWD, 0, FWD);
}

void turnAround() {
  Serial.println(F("[motor] Turning around (kiri mundur, kanan maju)..."));
  // motor kanan maju, kiri mundur -> putar balik
  motor_drive(SPD_TURN, REV, SPD_TURN, FWD);
  delay(1400);
  stopMotors();
  delay(100);
}

void enterState(State s) {
  prevState  = state;
  state      = s;
  stateEnter = millis();
  lastInput  = millis();

  Serial.print(F(">>> State: "));
  switch (s) {
    case S_GO_TO_PATIENT:  Serial.println(F("GO_TO_PATIENT"));  break;
    case S_ASK_MOOD:       Serial.println(F("ASK_MOOD"));       break;
    case S_MOOD_INPUT:     Serial.println(F("MOOD_INPUT"));     break;
    case S_RETURN_TO_BASE: Serial.println(F("RETURN_TO_BASE")); break;
    case S_AT_BASE:        Serial.println(F("AT_BASE"));        break;
    case S_EMERGENCY:      Serial.println(F("EMERGENCY"));      break;
  }
}

void lineFollowStep(uint8_t ir) {
  bool left   = ir & IR_LEFT;
  bool center = ir & IR_CENTER;
  bool right  = ir & IR_RIGHT;

  if (center) {
    // Tengah hitam: jalan lurus no matter what
    motor_drive(SPD_STRAIGHT, FWD, SPD_STRAIGHT, FWD);
  } else if (right) {
    // Hanya kanan hitam: robot geser ke kiri, perlu belok kanan
    // -> kiri lebih cepat dari kanan
    motor_drive(SPD_FAST, FWD, SPD_SLOW, FWD);
  } else if (left) {
    // Hanya kiri hitam: robot geser ke kanan, perlu belok kiri
    // -> kanan lebih cepat dari kiri
    motor_drive(SPD_SLOW, FWD, SPD_FAST, FWD);
  } else {
    stopMotors();
  }
}

void setup() {
  // --- 1. Serial paling pertama supaya debug langsung keluar ---
  Serial.begin(9600);
  Serial.println();
  Serial.println(F("================================="));
  Serial.println(F("  Patient Mood Tracker Robot     "));
  Serial.println(F("================================="));

  // --- 2. Hardware assembly init (GPIO, Timer1 PWM) ---
  hw_init();

  // --- 3. I2C + LCD init ---
  // Wire.begin() pertama, beri jeda 100 ms supaya bus Proteus stabil
  Wire.begin();
  delay(100);

  // Cek alamat I2C (debug Proteus)
  Wire.beginTransmission(LCD_I2C_ADDR);
  uint8_t err = Wire.endTransmission();
  if (err == 0) {
    Serial.print(F("[I2C] LCD ditemukan di 0x"));
    Serial.println(LCD_I2C_ADDR, HEX);
  } else {
    Serial.print(F("[I2C] WARN: tidak ada respon di 0x"));
    Serial.print(LCD_I2C_ADDR, HEX);
    Serial.println(F(" -> coba ganti LCD_I2C_ADDR ke 0x3F"));
  }

  // FIX UTAMA: lcd.init() lalu lcd.begin(16,2) secara eksplisit
  // Beberapa versi library tidak auto-call begin() di dalam init()
  lcd.init();
  delay(50);          // beri LCD waktu proses inisialisasi 4-bit
  lcd.begin(16, 2);   // << FIX: pastikan 4-bit init sequence terkirim
  delay(50);
  lcd.backlight();

  // --- 4. LED & Buzzer default ---
  set_status_led(1);  // Status LED nyala terus
  set_alarm_led(0);
  set_buzzer(0);

  // --- 5. Layar awal ---
  lcdWrite("System Ready", "");
  Serial.println(F("[LCD] System Ready"));
  delay(1200);

  // --- 6. Mulai state pertama ---
  animDots = 0;
  lastAnim = millis();
  lcdGoingToPatient(animDots);
  enterState(S_GO_TO_PATIENT);
}

void loop() {
  // Baca tombol + edge detection (hanya proses saat tombol baru ditekan)
  uint8_t btn  = read_buttons();
  uint8_t edge = btn & ~prevBtn;
  prevBtn = btn;

  bool edgePlus  = edge & BTN_PLUS;
  bool edgeMinus = edge & BTN_MINUS;
  bool edgeOkay  = edge & BTN_OKAY;
  bool edgeHelp  = edge & BTN_HELP;

  if (edgePlus)  Serial.println(F("[btn] MOOD+"));
  if (edgeMinus) Serial.println(F("[btn] MOOD-"));
  if (edgeOkay)  Serial.println(F("[btn] OKAY"));
  if (edgeHelp)  Serial.println(F("[btn] HELP"));

  // HELP bisa dipencet kapanpun kecuali saat sudah EMERGENCY
  if (edgeHelp && state != S_EMERGENCY) {
    stopMotors();
    enterState(S_EMERGENCY);
    lcdWrite("  EMERGENCY!", "Press OK to back");
    set_alarm_led(1);
    set_buzzer(1);
    blinkOn   = true;
    lastBlink = millis();
  }

  // -----------------------------------------------------------------------
  switch (state) {

    case S_GO_TO_PATIENT: {
      uint8_t ir = read_ir_sensors();

      if ((ir & IR_ALL) == 0) {
        // Semua putih = sampai di pasien
        stopMotors();
        Serial.println(F("[sensor] Semua IR putih -> sampai di pasien"));
        delay(5000);          // tunggu 5 detik
        lcdWrite("How are you", "doing?");
        enterState(S_ASK_MOOD);
      } else {
        lineFollowStep(ir);

        // Update animasi dot setiap 500 ms
        if (millis() - lastAnim >= 500) {
          lastAnim = millis();
          animDots = (animDots + 1) % 4;
          lcdGoingToPatient(animDots);
        }
      }
      break;
    }

    case S_ASK_MOOD: {
      if (millis() - stateEnter >= 5000) {
        mood = 4;   // default mood
        lcdMood(mood);
        enterState(S_MOOD_INPUT);
      }
      break;
    }

    case S_MOOD_INPUT: {
      bool changed = false;
      if (edgePlus  && mood < 7) { mood++; changed = true; }
      if (edgeMinus && mood > 1) { mood--; changed = true; }

      if (changed) {
        lcdMood(mood);
        lastInput = millis();
      }

      if (edgeOkay) {
        savedMood = mood;
        Serial.print(F("[data] Mood disimpan = "));
        Serial.println(savedMood);
        lcdWrite("Mood saved:", "Returning home");
        delay(900);
        lcdWrite("Returning", "to base");
        turnAround();
        enterState(S_RETURN_TO_BASE);
      }
      else if (millis() - lastInput >= 30000) {
        savedMood = mood;
        Serial.print(F("[data] Timeout, mood disimpan = "));
        Serial.println(savedMood);
        lcdWrite("Timeout!", "Returning home");
        delay(900);
        lcdWrite("Returning", "to base");
        turnAround();
        enterState(S_RETURN_TO_BASE);
      }
      break;
    }

    case S_RETURN_TO_BASE: {
      uint8_t ir = read_ir_sensors();

      if ((ir & IR_ALL) == IR_ALL) {
        // Semua hitam = sampai di base
        stopMotors();
        Serial.println(F("[sensor] Semua IR hitam -> sampai di base"));
        lcdWrite("Arrived at base", "Mood logged :)");
        enterState(S_AT_BASE);
      } else {
        lineFollowStep(ir);
      }
      break;
    }

    case S_AT_BASE: {
      if (edgeOkay) {
        lcdWrite("Restarting...", "");
        delay(800);
        animDots = 0;
        lastAnim = millis();
        lcdGoingToPatient(animDots);
        enterState(S_GO_TO_PATIENT);
      }
      break;
    }

    case S_EMERGENCY: {
      if (millis() - lastBlink >= 250) {
        lastBlink = millis();
        blinkOn   = !blinkOn;
        set_alarm_led(blinkOn ? 1 : 0);
        set_buzzer  (blinkOn ? 1 : 0);
      }
      if (edgeOkay) {
        set_alarm_led(0);
        set_buzzer(0);
        blinkOn = false;
        lcdWrite("Returning", "to base");
        turnAround();
        enterState(S_RETURN_TO_BASE);
      }
      break;
    }
  } // end switch
}
