library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.ntt_pkg.all;

entity mod_mult_tb is
    generic (
        EXHAUSTIVE : boolean := false   -- true: test every (a,b) pair (slow)
    );
end entity mod_mult_tb;

architecture sim of mod_mult_tb is

    constant CLK_PERIOD : time    := 10 ns;
    constant LAT        : integer := 4;

    signal clk       : std_logic := '0';
    signal rst       : std_logic := '1';
    signal valid_in  : std_logic := '0';
    signal a_in      : coeff_t := (others => '0');
    signal b_in      : coeff_t := (others => '0');
    signal valid_out : std_logic;
    signal p_out     : coeff_t;

    signal done      : boolean := false;
    signal n_err     : integer := 0;
    signal n_chk     : integer := 0;

    -- reference pipeline
    type int_arr_t is array (0 to LAT-1) of integer;
    signal m_valid : std_logic_vector(0 to LAT-1) := (others => '0');
    signal m_p     : int_arr_t := (others => 0);

    function to_cv(x : integer) return coeff_t is
    begin
        return coeff_t(to_unsigned(x, CW));
    end function;

begin

    clk <= not clk after CLK_PERIOD/2 when not done;

    dut : entity work.mod_mult
        port map (
            clk       => clk,
            rst       => rst,
            valid_in  => valid_in,
            a_in      => a_in,
            b_in      => b_in,
            valid_out => valid_out,
            p_out     => p_out
        );

    ---------------------------------------------------------------------
    -- Reference model & check
    ---------------------------------------------------------------------
    checker : process(clk)
        variable v_err : integer := 0;
        variable v_chk : integer := 0;
        variable got   : integer;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                m_valid <= (others => '0');
            else
                if valid_out /= m_valid(LAT-1) then
                    report "valid_out mismatch: got " & std_logic'image(valid_out) &
                           " expected " & std_logic'image(m_valid(LAT-1))
                           severity error;
                    v_err := v_err + 1;
                elsif m_valid(LAT-1) = '1' then
                    v_chk := v_chk + 1;
                    got := to_integer(unsigned(p_out));
                    if got /= m_p(LAT-1) then
                        report "DATA mismatch: p_out=" & integer'image(got) &
                               " expected " & integer'image(m_p(LAT-1))
                               severity error;
                        v_err := v_err + 1;
                    end if;
                end if;

                m_valid <= valid_in & m_valid(0 to LAT-2);
                m_p     <= ((to_integer(unsigned(a_in)) *
                             to_integer(unsigned(b_in))) mod Q_MOD)
                           & m_p(0 to LAT-2);
            end if;
            n_err <= v_err;
            n_chk <= v_chk;
        end if;
    end process;

    stim : process
        variable seed1  : positive := 777;
        variable seed2  : positive := 999;
        variable issued : integer := 0;

        impure function rnd(lo, hi : integer) return integer is
            variable r : real;
        begin
            uniform(seed1, seed2, r);
            return lo + integer(floor(r * real(hi - lo + 1)));
        end function;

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

        procedure drive(v : std_logic; a, b : integer) is
        begin
            wait until falling_edge(clk);
            valid_in <= v;
            a_in     <= to_cv(a);
            b_in     <= to_cv(b);
            if v = '1' then
                issued := issued + 1;
            end if;
        end procedure;

        -- idle cycles; junk (still < 2^13) on the buses must be ignored
        procedure idle(n : integer) is
        begin
            for k in 1 to n loop
                drive('0', rnd(0, 2**CW - 1), rnd(0, 2**CW - 1));
            end loop;
        end procedure;

        type pair_t is array (0 to 1) of integer;
        type pair_vec_t is array (natural range <>) of pair_t;

        constant CORNERS : pair_vec_t := (
            (0, 0), (0, 1), (1, 0), (1, 1),
            (0, Q_MOD-1), (Q_MOD-1, 0),
            (1, Q_MOD-1), (Q_MOD-1, 1),
            (Q_MOD-1, Q_MOD-1),          -- largest product, result 1
            (Q_MOD-1, Q_MOD-2),
            (2, 1665), (1665, 2),        -- 2*1665 = q + 1  -> 1
            (1664, 1665), (1665, 1665),
            (64, 52),                    -- 64*52 = 3328 = q-1
            (17, 196), (196, 17),        -- 17*196 = 3332 = q+3
            (3303, 128), (128, 3303),    -- N_INV * 128 = 1 (mod q)
            (2580, 3000), (1729, 1729)
        );
        constant SWEEP_A : pair_t := (2580, Q_MOD - 1);
    begin
        ---------------- reset ----------------
        rst <= '1';
        wait for 8 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        idle(3);

        ---------------- 1. directed corners ----------------
        report "Test 1: directed corner cases";
        for i in CORNERS'range loop
            drive('1', CORNERS(i)(0), CORNERS(i)(1));
        end loop;
        idle(LAT + 2);

        ---------------- 2. identity / zero ----------------
        report "Test 2: a*1, a*0";
        for x in 0 to Q_MOD - 1 loop
            drive('1', x, 1);
        end loop;
        for x in 0 to Q_MOD - 1 loop
            drive('1', 0, x);
        end loop;
        idle(LAT + 2);

        ---------------- 3. sweep of b ----------------
        report "Test 3: sweep of b with fixed a";
        for j in SWEEP_A'range loop
            for x in 0 to Q_MOD - 1 loop
                drive('1', SWEEP_A(j), x);
            end loop;
        end loop;
        idle(LAT + 2);

        ---------------- 4. back-to-back random ----------------
        report "Test 4: back-to-back random products";
        for k in 1 to 20000 loop
            drive('1', rnd_coeff, rnd_coeff);
        end loop;
        idle(LAT + 2);

        ---------------- 5. random with bubbles ----------------
        report "Test 5: random products with valid bubbles";
        for k in 1 to 20000 loop
            if rnd(0, 3) = 0 then
                drive('0', rnd(0, 2**CW - 1), rnd(0, 2**CW - 1));
            else
                drive('1', rnd_coeff, rnd_coeff);
            end if;
        end loop;
        idle(LAT + 2);

        ---------------- 6. optional exhaustive ----------------
        if EXHAUSTIVE then
            report "Test 6: exhaustive sweep of all (a, b) pairs";
            for a in 0 to Q_MOD - 1 loop
                for b in 0 to Q_MOD - 1 loop
                    drive('1', a, b);
                end loop;
                if a mod 500 = 0 then
                    report "  ... a = " & integer'image(a);
                end if;
            end loop;
            idle(LAT + 2);
        end if;

        -- every issued item must have been checked
        wait for 2 * CLK_PERIOD;
        if n_chk /= issued then
            report "Item count mismatch: issued " & integer'image(issued) &
                   ", checked " & integer'image(n_chk) severity error;
        end if;

        ---------------- 7. reset with items in flight ----------------
        report "Test 7: reset with transactions in flight";
        for k in 1 to 6 loop
            drive('1', rnd_coeff, rnd_coeff);
        end loop;
        wait until falling_edge(clk);
        rst      <= '1';
        valid_in <= '0';
        wait for 8 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        idle(LAT + 2);
        for k in 1 to 100 loop               -- DUT must work again
            drive('1', rnd_coeff, rnd_coeff);
        end loop;
        idle(LAT + 4);

        ---------------- summary ----------------
        wait for 2 * CLK_PERIOD;
        report "Transactions checked: " & integer'image(n_chk) &
               "   errors: " & integer'image(n_err);
        if n_err = 0 and n_chk >= issued - 6 and n_chk <= issued then
            report "*** TEST PASSED ***" severity note;
        else
            report "*** TEST FAILED ***" severity error;
        end if;

        done <= true;
        wait;
    end process;

end architecture sim;