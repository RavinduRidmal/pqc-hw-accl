-------------------------------------------------------------------------------
-- tb_ntt_core.vhd
-- Self-checking testbench for ntt_core (VHDL-93 compatible, ports only).
--
-- PART A - RAM access in the idle state (ext_* interface)
--   A1  outputs after reset (busy = 0, done = 0)
--   A2  write all 256 words, read back every word
--   A3  bank isolation: overwrite only the even addresses, odd must be intact
--   A4  boundary addresses / values (0, 1, 254, 255 with 0 and q-1)
--   A5  ext_we = 0 with junk on ext_wdata must not change memory
--   A6  pipelined reads (new address every cycle, data one cycle later,
--       addresses in scrambled order so the even/odd bank select toggles)
--
-- PART B - control FSM (checked through busy / done / timing and the result)
--   B1  busy stays 0 while no start is given
--   B2  forward NTT: busy rises, done falls, busy/done never both high,
--       ext writes and extra start pulses while busy are ignored,
--       busy duration = ITERS * ITER_CYCLES + 1, done rises when busy falls
--       and stays high, result == FIPS 203 Alg. 9 reference
--   B3  inverse NTT of that result: done falls again on start, result ==
--       Alg. 10 reference (and equals the original input)
--   B4  inverse NTT of fresh data, then forward NTT of fresh data
--   B5  reset in the middle of a transform: busy = 0, done = 0, RAM usable
--       again, and a complete forward NTT afterwards is still correct
--
-- Reference model: Alg. 9 / Alg. 10 computed in the testbench with the
-- ZETAS table of ntt_pkg (ZETAS(k) must be a coeff_t, k = 1 .. 127).
--
-- Generics:
--   VERBOSE      true  -> print every single check (PASS and FAIL)
--   ITER_CYCLES  FSM cycles per butterfly-pair iteration:
--                SET_ADDR, READ_WAIT, READ_CAPTURE, BF_ISSUE (4)
--                + BF_WAIT (butterfly latency 6 + 1 = 7) + NEXT (1) = 12
--                Change this if the butterfly pipeline depth changes.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.ntt_pkg.all;

entity ntt_core_tb is
    generic (
        VERBOSE     : boolean := false;
        ITER_CYCLES : integer := 12
    );
end entity ntt_core_tb;

architecture sim of ntt_core_tb is

    constant CLK_PERIOD : time    := 10 ns;
    constant MAX_CYCLES : integer := 20000;    -- timeout for one transform

    constant FWD_ITERS  : integer := 112;           -- 448
    constant INV_ITERS  : integer := 144;     -- 576 (incl. scaling)

    signal clk       : std_logic := '0';
    signal rst       : std_logic := '1';
    signal ext_we    : std_logic := '0';
    signal ext_addr  : unsigned(7 downto 0) := (others => '0');
    signal ext_wdata : coeff_t := (others => '0');
    signal ext_rdata : coeff_t;
    signal start     : std_logic := '0';
    signal inverse   : std_logic := '0';
    signal busy      : std_logic;
    signal done      : std_logic;

    signal tb_done   : boolean := false;
    signal mon_err   : integer := 0;

    type coef_arr_t is array (0 to 255) of integer;

    function to_cv(x : integer) return coeff_t is
    begin
        return coeff_t(to_unsigned(x, CW));
    end function;

    ---------------------------------------------------------------------
    -- Reference NTT (FIPS 203 Algorithm 9)
    ---------------------------------------------------------------------
    function ref_ntt(f_in : coef_arr_t) return coef_arr_t is
        variable f : coef_arr_t := f_in;
        variable k, len, st, z, t : integer;
    begin
        k   := 1;
        len := 128;
        while len >= 2 loop
            st := 0;
            while st < 256 loop
                z := to_integer(unsigned(ZETAS(k)));
                k := k + 1;
                for j in st to st + len - 1 loop
                    t        := (z * f(j + len)) mod Q_MOD;
                    f(j + len) := (f(j) - t + Q_MOD) mod Q_MOD;
                    f(j)       := (f(j) + t) mod Q_MOD;
                end loop;
                st := st + 2 * len;
            end loop;
            len := len / 2;
        end loop;
        return f;
    end function;

    ---------------------------------------------------------------------
    -- Reference inverse NTT (FIPS 203 Algorithm 10), incl. 128^-1 scaling
    ---------------------------------------------------------------------
    function ref_intt(f_in : coef_arr_t) return coef_arr_t is
        variable f : coef_arr_t := f_in;
        variable k, len, st, z, t : integer;
    begin
        k   := 127;
        len := 2;
        while len <= 128 loop
            st := 0;
            while st < 256 loop
                z := to_integer(unsigned(ZETAS(k)));
                k := k - 1;
                for j in st to st + len - 1 loop
                    t          := f(j);
                    f(j)       := (t + f(j + len)) mod Q_MOD;
                    f(j + len) := (z * ((f(j + len) - t + Q_MOD) mod Q_MOD)) mod Q_MOD;
                end loop;
                st := st + 2 * len;
            end loop;
            len := len * 2;
        end loop;
        for j in 0 to 255 loop
            f(j) := (f(j) * N_INV) mod Q_MOD;
        end loop;
        return f;
    end function;

begin

    clk <= not clk after CLK_PERIOD/2 when not tb_done;

    dut : entity work.ntt_core
        port map (
            clk       => clk,
            rst       => rst,
            ext_we    => ext_we,
            ext_addr  => ext_addr,
            ext_wdata => ext_wdata,
            ext_rdata => ext_rdata,
            start     => start,
            inverse   => inverse,
            busy      => busy,
            done      => done
        );

    ---------------------------------------------------------------------
    -- FSM monitor (runs the whole time, sampled on falling edges)
    --   * busy and done are never high together
    --   * done is a level: it may only fall when busy rises (new start)
    --     (checks skipped while reset is active)
    ---------------------------------------------------------------------
    monitor : process(clk)
        variable v_err       : integer := 0;
        variable prev_done   : std_logic := '0';
        variable prev_busy   : std_logic := '0';
        variable prev_rst    : std_logic := '1';
    begin
        if falling_edge(clk) then
            if rst = '0' and prev_rst = '0' then
                if busy = '1' and done = '1' then
                    report "MONITOR: busy and done both high" severity error;
                    v_err := v_err + 1;
                end if;
                if prev_done = '1' and done = '0' and busy = '0' then
                    report "MONITOR: done fell without a new transform starting"
                        severity error;
                    v_err := v_err + 1;
                end if;
                if prev_busy = '1' and busy = '0' and done = '0' then
                    report "MONITOR: busy fell but done did not rise"
                        severity error;
                    v_err := v_err + 1;
                end if;
            end if;
            prev_done := done;
            prev_busy := busy;
            prev_rst  := rst;
            mon_err   <= v_err;
        end if;
    end process;

    ---------------------------------------------------------------------
    -- Stimulus and checks
    ---------------------------------------------------------------------
    stim : process
        variable seed1  : positive := 2468;
        variable seed2  : positive := 1357;
        variable errors : integer := 0;
        variable checks : integer := 0;

        variable mem    : coef_arr_t := (others => 0);   -- model of RAM content
        variable ref_a  : coef_arr_t;
        variable orig   : coef_arr_t;
        variable res    : coef_arr_t;
        variable rd     : integer;

        impure function rnd(lo, hi : integer) return integer is
            variable r : real;
        begin
            uniform(seed1, seed2, r);
            return lo + integer(floor(r * real(hi - lo + 1)));
        end function;

        -------------------------------------------------------------
        -- check helpers
        -------------------------------------------------------------
        procedure chk(name : string; idx, got, expv : integer) is
        begin
            checks := checks + 1;
            if got /= expv then
                errors := errors + 1;
                report "FAIL " & name & "[" & integer'image(idx) & "]: got " &
                       integer'image(got) & "  expected " & integer'image(expv)
                       severity error;
            elsif VERBOSE then
                report "PASS " & name & "[" & integer'image(idx) & "]: " &
                       integer'image(got) & " (exp " & integer'image(expv) & ")";
            end if;
        end procedure;

        procedure chk_bit(name : string; got, expv : std_logic) is
        begin
            checks := checks + 1;
            if got /= expv then
                errors := errors + 1;
                report "FAIL " & name & ": got " & std_logic'image(got) &
                       "  expected " & std_logic'image(expv) severity error;
            elsif VERBOSE then
                report "PASS " & name & ": " & std_logic'image(got);
            end if;
        end procedure;

        -------------------------------------------------------------
        -- external RAM access (inputs change on falling edges)
        -------------------------------------------------------------
        procedure ext_write(a, v : integer) is
        begin
            wait until falling_edge(clk);
            ext_we    <= '1';
            ext_addr  <= to_unsigned(a, 8);
            ext_wdata <= to_cv(v);
            mem(a)    := v;
        end procedure;

        procedure ext_stop is
        begin
            wait until falling_edge(clk);
            ext_we <= '0';
        end procedure;

        procedure ext_read(a : integer; v : out integer) is
        begin
            wait until falling_edge(clk);
            ext_we   <= '0';
            ext_addr <= to_unsigned(a, 8);
            wait until falling_edge(clk);      -- data valid one cycle after addr
            v := to_integer(unsigned(ext_rdata));
        end procedure;

        procedure load_all(arr : coef_arr_t) is
        begin
            for i in 0 to 255 loop
                ext_write(i, arr(i));
            end loop;
            ext_stop;
        end procedure;

        -- read every word and compare with 'expv'
        procedure read_all_check(name : string; expv : coef_arr_t) is
            variable v : integer;
        begin
            for i in 0 to 255 loop
                ext_read(i, v);
                chk(name, i, v, expv(i));
            end loop;
        end procedure;

        procedure idle(n : integer) is
        begin
            for i in 1 to n loop
                wait until falling_edge(clk);
            end loop;
        end procedure;

        -------------------------------------------------------------
        -- run one transform and check the FSM handshake + timing
        -------------------------------------------------------------
        procedure run_transform(inv : std_logic; iters : integer;
                                disturb : boolean; label_s : string) is
            variable cnt : integer := 0;
        begin
            chk_bit(label_s & " busy before start", busy, '0');

            wait until falling_edge(clk);
            inverse <= inv;
            start   <= '1';
            wait until falling_edge(clk);
            start   <= '0';

            -- first sample after the start edge
            chk_bit(label_s & " busy after start", busy, '1');
            chk_bit(label_s & " done cleared by start", done, '0');

            while busy = '1' loop
                cnt := cnt + 1;
                if disturb then
                    -- external writes while busy must be ignored
                    if cnt = 100 then
                        ext_we    <= '1';
                        ext_addr  <= to_unsigned(0, 8);
                        ext_wdata <= to_cv(1234);
                    elsif cnt = 103 then
                        ext_addr  <= to_unsigned(1, 8);
                        ext_wdata <= to_cv(2345);
                    elsif cnt = 106 then
                        ext_addr  <= to_unsigned(255, 8);
                        ext_wdata <= to_cv(3000);
                    elsif cnt = 110 then
                        ext_we    <= '0';
                    end if;
                    -- an extra start pulse while busy must be ignored
                    if cnt = 200 then
                        start <= '1';
                    elsif cnt = 201 then
                        start <= '0';
                    end if;
                    -- flipping 'inverse' while busy must have no effect
                    if cnt = 300 then
                        inverse <= not inv;
                    elsif cnt = 310 then
                        inverse <= inv;
                    end if;
                end if;

                if cnt > MAX_CYCLES then
                    report label_s & ": timeout waiting for busy to fall"
                        severity failure;
                end if;
                wait until falling_edge(clk);
            end loop;

            -- busy has just fallen
            chk_bit(label_s & " done when busy falls", done, '1');
            chk("busy cycles " & label_s, 0, cnt, iters * ITER_CYCLES + 1);
            report label_s & ": busy for " & integer'image(cnt) & " cycles (" &
                   integer'image(iters) & " iterations, " &
                   integer'image((cnt - 1) / iters) & " cycles/iteration)";

            -- done is a level and stays high
            for i in 1 to 10 loop
                wait until falling_edge(clk);
                chk_bit(label_s & " done level", done, '1');
                chk_bit(label_s & " busy idle", busy, '0');
            end loop;
        end procedure;

        procedure read_result(arr : out coef_arr_t) is
            variable v : integer;
        begin
            for i in 0 to 255 loop
                ext_read(i, v);
                arr(i) := v;
            end loop;
        end procedure;

        procedure compare_arrays(name : string; got, expv : coef_arr_t) is
        begin
            for i in 0 to 255 loop
                chk(name, i, got(i), expv(i));
            end loop;
        end procedure;

        variable tmp   : coef_arr_t;
        variable perm  : integer;
        variable v     : integer;
    begin
        ---------------- reset ----------------
        rst <= '1';
        wait for 5 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        idle(3);

        ---------------- PART A: RAM in idle ----------------
        report "PART A: RAM access in the idle state";

        -- A1: outputs after reset
        chk_bit("A1 busy after reset", busy, '0');
        chk_bit("A1 done after reset", done, '0');

        -- A2: write everything, read everything
        report "A2: write all 256 words, read back";
        for i in 0 to 255 loop
            ext_write(i, (i * 37 + 11) mod Q_MOD);
        end loop;
        ext_stop;
        read_all_check("A2", mem);

        -- A3: bank isolation (only even addresses are overwritten)
        report "A3: even/odd bank isolation";
        for i in 0 to 127 loop
            ext_write(2 * i, (i * 91 + 5) mod Q_MOD);
        end loop;
        ext_stop;
        read_all_check("A3", mem);

        -- A4: boundary addresses and values
        report "A4: boundary addresses / values";
        ext_write(0,   0);
        ext_write(1,   Q_MOD - 1);
        ext_write(254, Q_MOD - 1);
        ext_write(255, 0);
        ext_write(127, Q_MOD - 1);
        ext_write(128, 1);
        ext_stop;
        read_all_check("A4", mem);

        -- A5: ext_we = 0 with junk on the data bus must not write
        report "A5: no write without ext_we";
        for i in 0 to 255 loop
            wait until falling_edge(clk);
            ext_we    <= '0';
            ext_addr  <= to_unsigned(i, 8);
            ext_wdata <= to_cv(rnd(0, Q_MOD - 1));
        end loop;
        ext_stop;
        read_all_check("A5", mem);

        -- A6: pipelined reads, scrambled address order (bank toggles)
        report "A6: pipelined reads";
        for i in 0 to 256 loop
            wait until falling_edge(clk);
            if i >= 1 then
                chk("A6", ((i - 1) * 37 + 5) mod 256,
                    to_integer(unsigned(ext_rdata)),
                    mem(((i - 1) * 37 + 5) mod 256));
            end if;
            if i < 256 then
                ext_we   <= '0';
                ext_addr <= to_unsigned((i * 37 + 5) mod 256, 8);
            end if;
        end loop;

        ---------------- PART B: FSM ----------------
        report "PART B: control FSM";

        -- B1: nothing happens without start
        report "B1: idle without start";
        for i in 1 to 20 loop
            wait until falling_edge(clk);
            chk_bit("B1 busy", busy, '0');
            chk_bit("B1 done", done, '0');
        end loop;

        -- B2: forward NTT (with writes / start / inverse toggles while busy)
        report "B2: forward NTT";
        for i in 0 to 255 loop
            orig(i) := rnd(0, Q_MOD - 1);
        end loop;
        orig(0) := 0;
        orig(1) := Q_MOD - 1;
        orig(2) := 1;
        orig(255) := Q_MOD - 1;
        load_all(orig);
        ref_a := ref_ntt(orig);
        run_transform('0', FWD_ITERS, true, "B2");
        read_result(res);
        compare_arrays("B2 ntt", res, ref_a);

        -- B3: inverse NTT of the previous result
        report "B3: inverse NTT of the previous result";
        tmp := ref_intt(res);
        run_transform('1', INV_ITERS, true, "B3");
        read_result(res);
        compare_arrays("B3 intt", res, tmp);
        compare_arrays("B3 roundtrip", res, orig);

        -- B4: inverse on fresh data, then forward on fresh data
        report "B4: inverse then forward on fresh data";
        for i in 0 to 255 loop
            orig(i) := rnd(0, Q_MOD - 1);
        end loop;
        load_all(orig);
        run_transform('1', INV_ITERS, false, "B4a");
        read_result(res);
        compare_arrays("B4a intt", res, ref_intt(orig));

        for i in 0 to 255 loop
            orig(i) := rnd(0, Q_MOD - 1);
        end loop;
        load_all(orig);
        run_transform('0', FWD_ITERS, false, "B4b");
        read_result(res);
        compare_arrays("B4b ntt", res, ref_ntt(orig));

        -- B5: reset in the middle of a transform
        report "B5: reset during a transform";
        for i in 0 to 255 loop
            orig(i) := rnd(0, Q_MOD - 1);
        end loop;
        load_all(orig);
        wait until falling_edge(clk);
        inverse <= '0';
        start   <= '1';
        wait until falling_edge(clk);
        start   <= '0';
        idle(300);
        chk_bit("B5 busy before reset", busy, '1');
        rst <= '1';
        idle(3);
        chk_bit("B5 busy during reset", busy, '0');
        chk_bit("B5 done during reset", done, '0');
        rst <= '0';
        idle(5);
        chk_bit("B5 busy after reset", busy, '0');
        chk_bit("B5 done after reset", done, '0');

        -- RAM must be usable again, then a full transform must work
        for i in 0 to 4 loop
            ext_write(10 + i, 100 + i);
        end loop;
        ext_stop;
        for i in 0 to 4 loop
            ext_read(10 + i, rd);
            chk("B5 ram after reset", 10 + i, rd, 100 + i);
        end loop;
        for i in 0 to 255 loop
            orig(i) := rnd(0, Q_MOD - 1);
        end loop;
        load_all(orig);
        run_transform('0', FWD_ITERS, false, "B5");
        read_result(res);
        compare_arrays("B5 ntt", res, ref_ntt(orig));

        ---------------- summary ----------------
        idle(5);
        report "Checks: " & integer'image(checks) &
               "   data/handshake errors: " & integer'image(errors) &
               "   monitor errors: " & integer'image(mon_err);
        if errors = 0 and mon_err = 0 then
            report "*** TEST PASSED ***" severity note;
        else
            report "*** TEST FAILED ***" severity error;
        end if;

        tb_done <= true;
        wait;
    end process;

end architecture sim;