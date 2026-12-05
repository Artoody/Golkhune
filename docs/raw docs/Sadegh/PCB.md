\*\*Sensors\*\*

\- \*\*LDR light sensors (4):\*\* LDR1 to LDR4, each paired with a resistor (RLDR1 to RLDR4) as a voltage divider. Four of them suggests sun tracking or light-direction sensing.

\- \*\*Soil moisture sensor:\*\* a 3-pin header named `soil`.

\- \*\*DHT21 (AM2301):\*\* a temperature and humidity sensor on a 3-pin header.

\- \*\*MQ135 gas/air-quality sensor:\*\* a 4-pin header, with a `gas` net.

\- \*\*Smoke sensor:\*\* a 2-pin header named `Smoke`, with a `smoke` net. The file doesn't say which sensor type it is.



\*\*Actuators\*\*

\- \*\*Servos (4):\*\* Servo1 to Servo4 on 3-pin headers. They are probably for vents, windows or a light-tracking mechanism.

\- \*\*Water pump:\*\* a 2-pin header named `Pump`.

\- \*\*UV light:\*\* a 2-pin header named `UV`.

\- \*\*RGB light:\*\* a 3-pin header named `RGB`, probably a grow light.

\- \*\*Buzzer:\*\* LS2, an ABSM-1574 magnetic buzzer used as an alarm.

\- \*\*DC motors (2):\*\* the `Motors1` header (2×7) has `Motor1\_IN1/IN2` and `Motor2\_IN1/IN2` nets. That matches the input pins of an L298N-style motor driver module, but this is my inference, since the file only has the header.



\*\*Switching and drive\*\*

\- \*\*Relays (2):\*\* K1 and K2, both SPDT mini relays.

\- \*\*NPN transistors (4):\*\* Q1 to Q4, in SMD packages. They likely drive the relays, pump, UV light and buzzer, but I haven't traced which one drives what.

\- \*\*Diode:\*\* D1, a general-purpose diode, probably for protection.



\*\*Control and power\*\*

\- \*\*Microcontroller:\*\* an ESP32 DevKit V1 (U1), with Wi-Fi and Bluetooth.

\- \*\*Voltage regulator:\*\* VR1 in a D2PAK package, stepping the +12 V rail down to 3.3 V or VCC.

\- \*\*Battery:\*\* BT1, a multicell battery.

\- \*\*Power switch:\*\* S1, a single-pole single-throw switch.

