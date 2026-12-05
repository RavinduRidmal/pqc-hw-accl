-------------------------------------------------------------------------------
-- tb_ntt_core.vhd  -- self-checking testbench with an integer golden model
-- (FIPS 203 Alg. 9 / Alg. 10). Tests: NTT vs golden, NTT^-1 vs golden,
-- and NTT -> NTT^-1 round trip, over several random vectors.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity tb_ntt_core is
end entity;

architecture sim of tb_ntt_core is
    constant NUM_TESTS : integer := 4;
    constant CLK_P     : time := 10 ns;

    signal clk, rst : std_logic := '0';
    signal ext_we   : std_logic := '0';
    signal ext_addr : unsigned(7 downto 0) := (others => '0');
    signal ext_wdata, ext_rdata : coeff_t := (others => '0');
    signal start, inverse, busy, done : std_logic := '0';

    type int_arr is array (0 to 255) of integer;

    function golden_ntt(f_in : int_arr) return int_arr is
        variable f : int_arr := f_in;
        variable k, len, st, t : integer;
        variable z : integer;
    begin
        k := 1; len := 128;
        while len >= 2 loop
            st := 0;
            while st < 256 loop
                z := to_integer(unsigned(ZETAS(k))); k := k + 1;
                for j in st to st + len - 1 loop
                    t := (z * f(j + len)) mod Q_MOD;
                    f(j + len) := (f(j) - t + Q_MOD) mod Q_MOD;
                    f(j)       := (f(j) + t) mod Q_MOD;
                end loop;
                st := st + 2*len;
            end loop;
            len := len / 2;
        end loop;
        return f;
    end function;

    function golden_intt(f_in : int_arr) return int_arr is
        variable f : int_arr := f_in;
        variable k, len, st, t : integer;
        variable z : integer;
    begin
        k := 127; len := 2;
        while len <= 128 loop
            st := 0;
            while st < 256 loop
                z := to_integer(unsigned(ZETAS(k))); k := k - 1;
                for j in st to st + len - 1 loop
                    t := f(j);
                    f(j)       := (t + f(j + len)) mod Q_MOD;
                    f(j + len) := (z * ((f(j + len) - t + Q_MOD) mod Q_MOD)) mod Q_MOD;
                end loop;
                st := st + 2*len;
            end loop;
            len := len * 2;
        end loop;
        for i in 0 to 255 loop
            f(i) := (f(i) * N_INV) mod Q_MOD;
        end loop;
        return f;
    end function;

    signal errors : integer := 0;
    signal finished : boolean := false;
begin

    clk <= not clk after CLK_P/2 when not finished else clk;

    dut : entity work.ntt_core
        port map (clk => clk, rst => rst,
                  ext_we => ext_we, ext_addr => ext_addr,
                  ext_wdata => ext_wdata, ext_rdata => ext_rdata,
                  start => start, inverse => inverse, busy => busy, done => done);

    stim : process
        variable seed  : integer := 12345;
        variable vec, exp_v, rd, orig : int_arr;
        variable cyc : integer;

        procedure rnd(variable s : inout integer; variable r : out integer) is
        begin
            s := (s * 75 + 74) mod 65537;   -- small LCG, no 32-bit overflow
            r := s mod Q_MOD;
        end procedure;

        procedure load(v : in int_arr) is
        begin
            for i in 0 to 255 loop
                ext_we <= '1'; ext_addr <= to_unsigned(i, 8);
                ext_wdata <= to_coeff(v(i));
                wait until rising_edge(clk);
            end loop;
            ext_we <= '0';
            wait until rising_edge(clk);
        end procedure;

        procedure readback(v : out int_arr) is
        begin
            for i in 0 to 255 loop
                ext_addr <= to_unsigned(i, 8);
                wait until rising_edge(clk);   -- address sampled
                wait until rising_edge(clk);   -- data valid after this edge
                wait for 1 ns;
                v(i) := to_integer(unsigned(ext_rdata));
            end loop;
        end procedure;

        procedure run(inv : in std_logic) is
        begin
            inverse <= inv; start <= '1';
            wait until rising_edge(clk);
            start <= '0';
            cyc := 0;
            wait until rising_edge(clk);
            while done = '0' loop
                wait until rising_edge(clk);
                cyc := cyc + 1;
            end loop;
            report "transform (inverse=" & std_logic'image(inv) &
                   ") took " & integer'image(cyc) & " cycles";
        end procedure;

        procedure check(name : in string; a, b : in int_arr) is
            variable bad : integer := 0;
        begin
            for i in 0 to 255 loop
                if a(i) /= b(i) then
                    if bad < 5 then
                        report name & " mismatch @" & integer'image(i) &
                               " got " & integer'image(a(i)) &
                               " exp " & integer'image(b(i)) severity error;
                    end if;
                    bad := bad + 1;
                end if;
            end loop;
            if bad = 0 then report name & " OK"; end if;
            errors <= errors + bad;
        end procedure;
    begin
        rst <= '1';
        for i in 1 to 4 loop wait until rising_edge(clk); end loop;
        rst <= '0';
        wait until rising_edge(clk);

        for t in 1 to NUM_TESTS loop
            for i in 0 to 255 loop rnd(seed, orig(i)); end loop;
            if t = 1 then   -- corner values
                orig(0) := 0; orig(1) := Q_MOD-1; orig(2) := 1; orig(255) := Q_MOD-1;
            end if;

            -- forward NTT vs golden
            load(orig);
            run('0');
            readback(rd);
            exp_v := golden_ntt(orig);
            check("NTT       t" & integer'image(t), rd, exp_v);

            -- inverse of the hardware result == original (round trip)
            run('1');
            readback(rd);
            check("roundtrip t" & integer'image(t), rd, orig);

            -- inverse on arbitrary data vs golden
            for i in 0 to 255 loop rnd(seed, vec(i)); end loop;
            load(vec);
            run('1');
            readback(rd);
            exp_v := golden_intt(vec);
            check("INTT      t" & integer'image(t), rd, exp_v);
        end loop;

        if errors = 0 then report "ALL TESTS PASSED";
        else report "FAILED: " & integer'image(errors) & " mismatches" severity failure; end if;
        finished <= true;
        wait;
    end process;
end architecture;