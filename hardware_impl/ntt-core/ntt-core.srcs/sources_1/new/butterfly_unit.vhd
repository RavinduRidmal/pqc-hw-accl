-------------------------------------------------------------------------------
-- butterfly_unit.vhd
-- Single reconfigurable butterfly (replaces butterfly_ct.vhd). One modular
-- multiplier is shared by both butterfly types:
--
--   inv = '0'  Cooley-Tukey (forward NTT)
--                t  = zeta * b          mod q
--                a' = a + t             mod q
--                b' = a - t             mod q
--
--   inv = '1'  Gentleman-Sande (inverse NTT, FIPS 203 Alg. 10)
--                a' = a + b             mod q
--                b' = zeta * (b - a)    mod q
--
-- Pipeline (6 cycles, fully pipelined, one new butterfly per cycle):
--   stage 0   : pre add/sub (inverse only) + operand select, registered
--   stage 1-4 : mod_mult (1 multiply + 3 Barrett)
--   stage 5   : post add/sub (forward) / pass-through (inverse), registered
-- 'a' (or a+b for inverse) and 'inv' are delayed alongside the multiplier.
--
-- Trick used by the core for the final 128^-1 scaling: with inv='0', a=0,
-- zeta=N_INV, b=x  ->  a' = N_INV * x mod q.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity butterfly_unit is
    port (
        clk       : in  std_logic;
        rst       : in  std_logic;
        valid_in  : in  std_logic;
        inv       : in  std_logic;   -- '0' = CT (forward), '1' = GS (inverse)
        a_in      : in  coeff_t;
        b_in      : in  coeff_t;
        zeta_in   : in  coeff_t;
        valid_out : out std_logic;
        a_out     : out coeff_t;
        b_out     : out coeff_t
    );
end entity butterfly_unit;

architecture rtl of butterfly_unit is

    constant MULT_LAT : integer := 4; -- mod_mult latency in cycles

    -- stage 0 registers
    signal pre_valid : std_logic := '0';
    signal mult_b    : coeff_t := (others => '0');
    signal zeta_r    : coeff_t := (others => '0');
    signal pass_a    : coeff_t := (others => '0');
    signal inv_r     : std_logic := '0';

    -- delay line alongside the multiplier
    type a_delay_t is array (0 to MULT_LAT-1) of coeff_t;
    signal a_delay   : a_delay_t := (others => (others => '0'));
    signal inv_delay : std_logic_vector(MULT_LAT-1 downto 0) := (others => '0');

    signal t_val   : coeff_t;
    signal t_valid : std_logic;

begin

    ---------------------------------------------------------------------
    -- Stage 0: pre add/sub for the GS butterfly, operand select
    ---------------------------------------------------------------------
    process(clk)
        variable a_u, b_u : unsigned(CW-1 downto 0);
        variable s_v      : unsigned(CW downto 0);
        variable d_v      : signed(CW downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                pre_valid <= '0';
            else
                a_u := unsigned(a_in);
                b_u := unsigned(b_in);

                s_v := resize(a_u, CW+1) + resize(b_u, CW+1);
                if s_v >= to_unsigned(Q_MOD, CW+1) then
                    s_v := s_v - to_unsigned(Q_MOD, CW+1);
                end if;

                d_v := signed(resize(b_u, CW+1)) - signed(resize(a_u, CW+1));
                if d_v < 0 then
                    d_v := d_v + to_signed(Q_MOD, CW+1);
                end if;

                if inv = '1' then
                    mult_b <= std_logic_vector(resize(unsigned(d_v), CW));
                    pass_a <= std_logic_vector(resize(s_v, CW));
                else
                    mult_b <= b_in;
                    pass_a <= a_in;
                end if;
                zeta_r    <= zeta_in;
                inv_r     <= inv;
                pre_valid <= valid_in;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------
    -- Delay line carrying 'a' (or a+b) and 'inv' next to the multiplier
    ---------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                a_delay   <= (others => (others => '0'));
                inv_delay <= (others => '0');
            else
                a_delay(0)   <= pass_a;
                inv_delay(0) <= inv_r;
                for i in 1 to MULT_LAT-1 loop
                    a_delay(i)   <= a_delay(i-1);
                    inv_delay(i) <= inv_delay(i-1);
                end loop;
            end if;
        end if;
    end process;

    u_mult : entity work.mod_mult
        port map (
            clk       => clk,
            rst       => rst,
            valid_in  => pre_valid,
            a_in      => zeta_r,
            b_in      => mult_b,
            valid_out => t_valid,
            p_out     => t_val
        );

    ---------------------------------------------------------------------
    -- Final stage: CT add/sub, or GS pass-through
    ---------------------------------------------------------------------
    process(clk)
        variable a_u, t_u : unsigned(CW-1 downto 0);
        variable sum_v    : unsigned(CW downto 0);
        variable diff_v   : signed(CW downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                valid_out <= '0';
            else
                a_u := unsigned(a_delay(MULT_LAT-1));
                t_u := unsigned(t_val);

                sum_v := resize(a_u, CW+1) + resize(t_u, CW+1);
                if sum_v >= to_unsigned(Q_MOD, CW+1) then
                    sum_v := sum_v - to_unsigned(Q_MOD, CW+1);
                end if;

                diff_v := signed(resize(a_u, CW+1)) - signed(resize(t_u, CW+1));
                if diff_v < 0 then
                    diff_v := diff_v + to_signed(Q_MOD, CW+1);
                end if;

                if inv_delay(MULT_LAT-1) = '1' then
                    a_out <= a_delay(MULT_LAT-1);   -- already (a+b) mod q
                    b_out <= t_val;                 -- zeta * (b-a) mod q
                else
                    a_out <= std_logic_vector(resize(sum_v, CW));
                    b_out <= std_logic_vector(resize(unsigned(diff_v), CW));
                end if;
                valid_out <= t_valid;
            end if;
        end if;
    end process;

end architecture rtl;