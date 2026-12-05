-------------------------------------------------------------------------------
-- mod_mult.vhd
-- Computes (a * b) mod Q_MOD for two 13-bit operands using a plain multiply
-- followed by Barrett reduction. Total latency = 1 (multiply) + 3 (barrett)
-- = 4 cycles, fully pipelined (new inputs can be accepted every cycle).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity mod_mult is
    port (
        clk       : in  std_logic;
        rst       : in  std_logic;
        valid_in  : in  std_logic;
        a_in      : in  coeff_t;
        b_in      : in  coeff_t;
        valid_out : out std_logic;
        p_out     : out coeff_t
    );
end entity mod_mult;

architecture rtl of mod_mult is

    signal prod      : unsigned(25 downto 0);
    signal prod_valid: std_logic;

begin

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                prod_valid <= '0';
            else
                prod       <= resize(unsigned(a_in) * unsigned(b_in), 26);
                prod_valid <= valid_in;
            end if;
        end if;
    end process;

    u_barrett : entity work.barrett_reduce
        port map (
            clk       => clk,
            rst       => rst,
            valid_in  => prod_valid,
            x_in      => prod,
            valid_out => valid_out,
            r_out     => p_out
        );

end architecture rtl;
