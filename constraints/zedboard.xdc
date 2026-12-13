## =============================================================================
## Digilent ZedBoard (XC7Z020-CLG484-1) Constraints for KWT-Tiny SoC
## =============================================================================

## 100 MHz Onboard PL Clock (Pin Y9) -> Divided internally to 50 MHz
set_property PACKAGE_PIN Y9 [get_ports {clk_100m}]
set_property IOSTANDARD LVCMOS33 [get_ports {clk_100m}]
create_clock -period 10.000 -name sys_clk_100m [get_ports {clk_100m}]
create_generated_clock -name clk_50m -source [get_ports {clk_100m}] -divide_by 2 [get_pins {u_clk_rst/clk_50m_reg/Q}]

## Push-Buttons (BTNU = Reset, BTNC = Start Inference)
set_property PACKAGE_PIN T18 [get_ports {rst_btn}]
set_property IOSTANDARD LVCMOS18 [get_ports {rst_btn}]

set_property PACKAGE_PIN P16 [get_ports {btn_start}]
set_property IOSTANDARD LVCMOS18 [get_ports {btn_start}]

## Slide Switches SW[2:0] (Select preloaded 5-class MFSC clip)
set_property PACKAGE_PIN F22 [get_ports {sw[0]}]
set_property IOSTANDARD LVCMOS18 [get_ports {sw[0]}]
set_property PACKAGE_PIN G22 [get_ports {sw[1]}]
set_property IOSTANDARD LVCMOS18 [get_ports {sw[1]}]
set_property PACKAGE_PIN H22 [get_ports {sw[2]}]
set_property IOSTANDARD LVCMOS18 [get_ports {sw[2]}]

## User LEDs LD[7:0] (LD0=Done, LD[3:1]=Class ID 0..4, LD7=Heartbeat)
set_property PACKAGE_PIN T22 [get_ports {led[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[0]}]
set_property PACKAGE_PIN T21 [get_ports {led[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[1]}]
set_property PACKAGE_PIN U22 [get_ports {led[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[2]}]
set_property PACKAGE_PIN U21 [get_ports {led[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[3]}]
set_property PACKAGE_PIN V22 [get_ports {led[4]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[4]}]
set_property PACKAGE_PIN W22 [get_ports {led[5]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[5]}]
set_property PACKAGE_PIN U19 [get_ports {led[6]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[6]}]
set_property PACKAGE_PIN U14 [get_ports {led[7]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[7]}]

## Pmod JA (3.3V USB-to-TTL UART: JA1 = TXD to PC, JA2 = RXD from PC)
set_property PACKAGE_PIN Y11 [get_ports {uart_tx_pin}]
set_property IOSTANDARD LVCMOS33 [get_ports {uart_tx_pin}]
set_property PACKAGE_PIN AA11 [get_ports {uart_rx_pin}]
set_property IOSTANDARD LVCMOS33 [get_ports {uart_rx_pin}]
