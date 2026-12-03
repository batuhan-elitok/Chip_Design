# 100 MHz target, common to both integration tops. Not a timing result.
create_clock -name sys_clk -period 10.000 [get_ports aclk]
# Board-specific PACKAGE_PIN and IOSTANDARD are deliberately not assigned.
