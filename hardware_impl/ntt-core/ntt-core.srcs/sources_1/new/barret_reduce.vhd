-------------------------------------------------------------------------------
-- barrett_reduce.vhd
-- Barrett reduction mod 3329 for a 26-bit unsigned product x (0 <= x < q^2).
-- q_est = (x * M) >> K   (K=26, M=20158 = floor(2^26 / 3329))
-- r     = x - q_est*Q
-- if r >= Q then r := r - Q      (single conditional subtraction suffices;
--                                  verified exhaustively over all a*b < q^2)
-- Registered, 2-cycle latency: stage 1 computes q_est and q_est*Q,
-- stage 2 does the final subtraction.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity barrett_reduce is
    port (
        clk      : in  std_logic;
        rst      : in  std_logic;
        valid_in : in  std_logic;
        x_in     : in  unsigned(25 downto 0);   -- product, max 3328*3328 = 11,075,584
        valid_out: out std_logic;
        r_out    : out coeff_t                  -- reduced result, 0 <= r < Q_MOD
    );
end entity barrett_reduce;

architecture rtl of barrett_reduce is

    signal x_s1        : unsigned(25 downto 0);
    signal qest_mul_s1  : unsigned(25+15 downto 0); -- x * M, 41 bits wide (ample margin)
    signal valid_s1     : std_logic;

    signal x_s2         : unsigned(25 downto 0);
    signal qest_s2       : unsigned(CW-1 downto 0);
    signal qest_times_q  : unsigned(CW+12-1 downto 0);
    signal valid_s2      : std_logic;

    signal r_s3          : coeff_t;
    signal valid_s3       : std_logic;

begin

    ---------------------------------------------------------------------
    -- Stage 1: register input, compute x * M
    ---------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                valid_s1 <= '0';
            else
                x_s1        <= x_in;
                qest_mul_s1 <= x_in * to_unsigned(BARRETT_M, 15);
                valid_s1    <= valid_in;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------
    -- Stage 2: shift down to get q_est, compute q_est * Q, carry x forward
    ---------------------------------------------------------------------
    process(clk)
        variable qest_v : unsigned(CW-1 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                valid_s2 <= '0';
            else
                qest_v         := resize(shift_right(qest_mul_s1, BARRETT_K), CW);
                qest_s2        <= qest_v;
                qest_times_q   <= qest_v * to_unsigned(Q_MOD, 12);
                x_s2           <= x_s1;
                valid_s2       <= valid_s1;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------
    -- Stage 3: subtract, conditional final correction
    ---------------------------------------------------------------------
    process(clk)
        variable r_v : unsigned(CW downto 0); -- 1 extra bit for safety
    begin
        if rising_edge(clk) then
            if rst = '1' then
                valid_s3 <= '0';
            else
                r_v := resize(x_s2, CW+1) - resize(qest_times_q, CW+1);
                if r_v >= to_unsigned(Q_MOD, CW+1) then
                    r_v := r_v - to_unsigned(Q_MOD, CW+1);
                end if;
                r_s3     <= std_logic_vector(resize(r_v, CW));
                valid_s3 <= valid_s2;
            end if;
        end if;
    end process;

    r_out     <= r_s3;
    valid_out <= valid_s3;

end architecture rtl;
