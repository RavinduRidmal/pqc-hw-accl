-------------------------------------------------------------------------------
-- tb_butterfly_unit.vhd
-- Self-checking testbench for butterfly_unit (VHDL-93 compatible).
--
-- Method: a cycle-accurate reference model (6-stage shift register of expected
-- results) runs next to the DUT. Every rising edge the DUT outputs are compared
-- with the model's last stage, so this checks BOTH the data and the 6-cycle
-- latency / valid timing (including bubbles and reset behaviour).
--
-- Tests:
--   1. Directed corner cases (0, 1, q-1, N_INV, both butterfly types)
--   2. N_INV scaling trick (inv='0', a=0, zeta=N_INV -> N_INV*x mod q)
--   3. Exhaustive-ish sweep of b with fixed zeta (CT and GS)
--   4. Back-to-back random stream, CT/GS mixed every cycle
--   5. Random stream with random valid bubbles
--   6. Mid-stream reset
--
-- Assumes ntt_pkg provides: coeff_t (std_logic_vector(CW-1 downto 0)),
-- CW, Q_MOD (3329) and N_INV.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.ntt_pkg.all;

entity butterfly_unit_tb is
end entity butterfly_unit_tb;

architecture sim of butterfly_unit_tb is

    constant CLK_PERIOD : time    := 10 ns;
    constant LAT        : integer := 6;     -- expected total latency

    signal clk       : std_logic := '0';
    signal rst       : std_logic := '1';
    signal valid_in  : std_logic := '0';
    signal inv       : std_logic := '0';
    signal a_in      : coeff_t := (others => '0');
    signal b_in      : coeff_t := (others => '0');
    signal zeta_in   : coeff_t := (others => '0');
    signal valid_out : std_logic;
    signal a_out     : coeff_t;
    signal b_out     : coeff_t;

    signal done      : boolean := false;
    signal n_err     : integer := 0;
    signal n_chk     : integer := 0;

    -- reference model pipeline
    type int_arr_t is array (0 to LAT-1) of integer;
    signal m_valid : std_logic_vector(0 to LAT-1) := (others => '0');
    signal m_a     : int_arr_t := (others => 0);
    signal m_b     : int_arr_t := (others => 0);

    function to_cv(x : integer) return coeff_t is
    begin
        return coeff_t(to_unsigned(x, CW));
    end function;

    function to_int(x : coeff_t) return integer is
    begin
        return to_integer(unsigned(x));
    end function;

    -- expected a' / b' for either butterfly type
    function exp_a(i : std_logic; a, b, z : integer) return integer is
    begin
        if i = '1' then
            return (a + b) mod Q_MOD;
        else
            return (a + ((z * b) mod Q_MOD)) mod Q_MOD;
        end if;
    end function;

    function exp_b(i : std_logic; a, b, z : integer) return integer is
    begin
        if i = '1' then
            return (z * ((b - a + Q_MOD) mod Q_MOD)) mod Q_MOD;
        else
            return (a - ((z * b) mod Q_MOD) + Q_MOD) mod Q_MOD;
        end if;
    end function;

begin

    ---------------------------------------------------------------------
    -- Clock (stops when the test is done so the simulation ends)
    ---------------------------------------------------------------------
    clk <= not clk after CLK_PERIOD/2 when not done;

    ---------------------------------------------------------------------
    -- DUT
    ---------------------------------------------------------------------
    dut : entity work.butterfly_unit
        port map (
            clk       => clk,
            rst       => rst,
            valid_in  => valid_in,
            inv       => inv,
            a_in      => a_in,
            b_in      => b_in,
            zeta_in   => zeta_in,
            valid_out => valid_out,
            a_out     => a_out,
            b_out     => b_out
        );

    ---------------------------------------------------------------------
    -- Reference model + checker
    ---------------------------------------------------------------------
    checker : process(clk)
        variable v_err : integer := 0;
        variable v_chk : integer := 0;
        variable ea, eb : integer;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                m_valid <= (others => '0');
            else
                -- compare DUT outputs against the oldest model stage
                if valid_out /= m_valid(LAT-1) then
                    report "valid_out mismatch: got " & std_logic'image(valid_out) &
                           " expected " & std_logic'image(m_valid(LAT-1))
                           severity error;
                    v_err := v_err + 1;
                elsif m_valid(LAT-1) = '1' then
                    v_chk := v_chk + 1;
                    if to_int(a_out) /= m_a(LAT-1) or
                       to_int(b_out) /= m_b(LAT-1) then
                        report "DATA mismatch: a_out=" & integer'image(to_int(a_out)) &
                               " (exp " & integer'image(m_a(LAT-1)) & ")  b_out=" &
                               integer'image(to_int(b_out)) &
                               " (exp " & integer'image(m_b(LAT-1)) & ")"
                               severity error;
                        v_err := v_err + 1;
                    end if;
                end if;

                -- compute expectation for the inputs sampled on this edge
                ea := exp_a(inv, to_int(a_in), to_int(b_in), to_int(zeta_in));
                eb := exp_b(inv, to_int(a_in), to_int(b_in), to_int(zeta_in));

                m_valid <= valid_in & m_valid(0 to LAT-2);
                m_a     <= ea & m_a(0 to LAT-2);
                m_b     <= eb & m_b(0 to LAT-2);
            end if;
            n_err <= v_err;
            n_chk <= v_chk;
        end if;
    end process;

    ---------------------------------------------------------------------
    -- Stimulus
    ---------------------------------------------------------------------
    stim : process
        variable seed1  : positive := 12345;
        variable seed2  : positive := 67890;
        variable issued : integer := 0;

        -- random integer in [lo, hi]
        impure function rnd(lo, hi : integer) return integer is
            variable r : real;
        begin
            uniform(seed1, seed2, r);
            return lo + integer(floor(r * real(hi - lo + 1)));
        end function;

        -- random coefficient, biased towards corner values
        impure function rnd_coeff return integer is
        begin
            case rnd(0, 9) is
                when 0      => return 0;
                when 1      => return 1;
                when 2      => return Q_MOD - 1;
                when 3      => return Q_MOD - 2;
                when others => return rnd(0, Q_MOD - 1);
            end case;
        end function;

        -- drive one cycle (inputs change on the falling edge)
        procedure drive(v : std_logic; i : std_logic; a, b, z : integer) is
        begin
            wait until falling_edge(clk);
            valid_in <= v;
            inv      <= i;
            a_in     <= to_cv(a);
            b_in     <= to_cv(b);
            zeta_in  <= to_cv(z);
            if v = '1' then
                issued := issued + 1;
            end if;
        end procedure;

        procedure idle(n : integer) is
        begin
            for k in 1 to n loop
                -- random junk on the buses with valid low: must be ignored
                drive('0', std_logic'val(rnd(0, 1) + 2), rnd_coeff, rnd_coeff, rnd_coeff);
            end loop;
        end procedure;

    begin
        ---------------- reset ----------------
        rst <= '1';
        wait for 8 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        idle(3);

        ---------------- 1. directed corners ----------------
        report "Test 1: directed corner cases";
        for t in 0 to 1 loop   -- t = inv
            drive('1', std_logic'val(2 + t), 0,          0,          0);
            drive('1', std_logic'val(2 + t), 0,          0,          1);
            drive('1', std_logic'val(2 + t), 0,          1,          1);
            drive('1', std_logic'val(2 + t), 1,          0,          1);
            drive('1', std_logic'val(2 + t), Q_MOD-1,    Q_MOD-1,    Q_MOD-1);
            drive('1', std_logic'val(2 + t), Q_MOD-1,    0,          Q_MOD-1);
            drive('1', std_logic'val(2 + t), 0,          Q_MOD-1,    Q_MOD-1);
            drive('1', std_logic'val(2 + t), Q_MOD-1,    1,          1);
            drive('1', std_logic'val(2 + t), 1,          Q_MOD-1,    1);
            drive('1', std_logic'val(2 + t), 1664,       1665,       17);
            drive('1', std_logic'val(2 + t), 1665,       1664,       N_INV);
        end loop;
        idle(LAT + 2);

        ---------------- 2. N_INV scaling trick ----------------
        report "Test 2: final scaling (a=0, zeta=N_INV, inv=0)";
        for x in 0 to 63 loop
            drive('1', '0', 0, x, N_INV);
        end loop;
        drive('1', '0', 0, Q_MOD-1, N_INV);
        idle(LAT + 2);

        ---------------- 3. sweep of b ----------------
        report "Test 3: sweep of b, CT and GS";
        for x in 0 to Q_MOD-1 loop
            drive('1', '0', 1234, x, 2580);
        end loop;
        for x in 0 to Q_MOD-1 loop
            drive('1', '1', 1234, x, 2580);
        end loop;
        idle(LAT + 2);

        ---------------- 4. back-to-back random ----------------
        report "Test 4: back-to-back random stream, mixed CT/GS";
        for k in 1 to 5000 loop
            drive('1', std_logic'val(2 + rnd(0, 1)),
                  rnd_coeff, rnd_coeff, rnd_coeff);
        end loop;
        idle(LAT + 2);

        ---------------- 5. random with bubbles ----------------
        report "Test 5: random stream with valid bubbles";
        for k in 1 to 5000 loop
            if rnd(0, 3) = 0 then
                drive('0', std_logic'val(2 + rnd(0, 1)),
                      rnd_coeff, rnd_coeff, rnd_coeff);
            else
                drive('1', std_logic'val(2 + rnd(0, 1)),
                      rnd_coeff, rnd_coeff, rnd_coeff);
            end if;
        end loop;
        idle(LAT + 2);

        ---------------- 6. reset in the middle of a stream ----------------
        report "Test 6: reset with transactions in flight";
        for k in 1 to 10 loop
            drive('1', std_logic'val(2 + rnd(0, 1)),
                  rnd_coeff, rnd_coeff, rnd_coeff);
        end loop;
        wait until falling_edge(clk);
        rst      <= '1';
        valid_in <= '0';
        wait for 8 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        idle(LAT + 2);
        -- DUT must be alive again after reset
        for k in 1 to 50 loop
            drive('1', std_logic'val(2 + rnd(0, 1)),
                  rnd_coeff, rnd_coeff, rnd_coeff);
        end loop;
        idle(LAT + 4);

        ---------------- summary ----------------
        wait for 2 * CLK_PERIOD;
        report "Transactions checked: " & integer'image(n_chk) &
               "   errors: " & integer'image(n_err);
        -- Test 6 flushes ~10 in-flight items on reset, so n_chk <= issued.
        if n_err = 0 and n_chk > 0 and n_chk <= issued then
            report "*** TEST PASSED ***" severity note;
        else
            report "*** TEST FAILED ***" severity error;
        end if;

        done <= true;
        wait;
    end process;

end architecture sim;