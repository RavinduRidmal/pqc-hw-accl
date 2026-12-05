-------------------------------------------------------------------------------
-- butterfly_2x.vhd
-- Two butterfly_unit instances working in lock-step on two butterflies that
-- share one twiddle factor (same group). Both units have identical latency
-- (6 cycles); valid_out comes from unit 0.
--   unit 0 : (a0, b0) -> (a0_out, b0_out)
--   unit 1 : (a1, b1) -> (a1_out, b1_out)
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity butterfly_2x is
    port (
        clk       : in  std_logic;
        rst       : in  std_logic;
        valid_in  : in  std_logic;
        inv       : in  std_logic;
        zeta_in   : in  coeff_t;
        a0_in     : in  coeff_t;
        b0_in     : in  coeff_t;
        a1_in     : in  coeff_t;
        b1_in     : in  coeff_t;
        valid_out : out std_logic;
        a0_out    : out coeff_t;
        b0_out    : out coeff_t;
        a1_out    : out coeff_t;
        b1_out    : out coeff_t
    );
end entity butterfly_2x;

architecture rtl of butterfly_2x is
    signal v1_unused : std_logic;
begin

    u_bf0 : entity work.butterfly_unit
        port map (
            clk => clk, rst => rst, valid_in => valid_in, inv => inv,
            a_in => a0_in, b_in => b0_in, zeta_in => zeta_in,
            valid_out => valid_out, a_out => a0_out, b_out => b0_out
        );

    u_bf1 : entity work.butterfly_unit
        port map (
            clk => clk, rst => rst, valid_in => valid_in, inv => inv,
            a_in => a1_in, b_in => b1_in, zeta_in => zeta_in,
            valid_out => v1_unused, a_out => a1_out, b_out => b1_out
        );

end architecture rtl;