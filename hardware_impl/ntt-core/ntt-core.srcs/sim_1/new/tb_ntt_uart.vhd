-------------------------------------------------------------------------------
-- tb_ntt_uart.vhd -- end-to-end testbench of ntt_uart_top over the serial line.
-- A bit-banging "host" drives RsRx; a monitor process decodes RsTx into a
-- queue. Checks every command of the protocol against an integer golden
-- model of FIPS 203 Alg. 9 / 10, plus the error paths.
-- The UART runs at 10 clocks per bit so the simulation stays short.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity tb_ntt_uart is
end entity;

architecture sim of tb_ntt_uart is
    constant CLK_P  : time := 10 ns;
    constant CPB    : integer := 10;               -- clocks per bit
    constant BIT_T  : time := CPB * CLK_P;
    constant TMO    : integer := 3000;             -- bridge timeout, clocks

    constant ACK : std_logic_vector(7 downto 0) := x"06";
    constant NAK : std_logic_vector(7 downto 0) := x"15";

    signal clk  : std_logic := '0';
    signal btnC : std_logic := '1';
    signal RsRx : std_logic := '1';
    signal RsTx : std_logic;
    signal led  : std_logic_vector(4 downto 0);

    type int_arr  is array (0 to 255) of integer;
    type byte_arr is array (0 to 4095) of std_logic_vector(7 downto 0);
    signal rxq    : byte_arr;
    signal rxq_wr : integer := 0;
    signal errors : integer := 0;
    signal mon_err : integer := 0;     -- written by the monitor only
    signal finished : boolean := false;

    function golden_ntt(f_in : int_arr) return int_arr is
        variable f : int_arr := f_in;
        variable k, len, st, t, z : integer;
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
        variable k, len, st, t, z : integer;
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
begin

    clk <= not clk after CLK_P/2 when not finished else clk;

    dut : entity work.ntt_uart_top
        generic map (CLK_FREQ_HZ => CPB * 1000, BAUD => 1000, TIMEOUT_CLKS => TMO)
        port map (clk => clk, btnC => btnC, RsRx => RsRx, RsTx => RsTx, led => led);

    ---------------------------------------------------------------------
    -- Monitor: decode the FPGA's serial output into a queue
    ---------------------------------------------------------------------
    mon : process
        variable b : std_logic_vector(7 downto 0);
    begin
        wait until falling_edge(RsTx);
        wait for BIT_T + BIT_T/2;                 -- middle of data bit 0
        for i in 0 to 7 loop
            b(i) := RsTx;
            wait for BIT_T;
        end loop;                                  -- now in the middle of the stop bit
        if RsTx /= '1' then
            report "TX framing error" severity error;
            mon_err <= mon_err + 1;
        end if;
        rxq(rxq_wr) <= b;
        rxq_wr      <= rxq_wr + 1;
    end process;

    ---------------------------------------------------------------------
    -- Stimulus
    ---------------------------------------------------------------------
    stim : process
        variable seed  : integer := 4321;
        variable orig, vec, exp_v, got : int_arr;
        variable base  : integer := 0;      -- queue read pointer
        variable t     : integer;

        procedure rnd(variable r : out integer) is
        begin
            seed := (seed * 75 + 74) mod 65537;
            r := seed mod Q_MOD;
        end procedure;

        procedure send_byte(b : in std_logic_vector(7 downto 0)) is
        begin
            RsRx <= '0'; wait for BIT_T;
            for i in 0 to 7 loop
                RsRx <= b(i); wait for BIT_T;
            end loop;
            RsRx <= '1'; wait for BIT_T;
        end procedure;

        procedure send_poly(v : in int_arr) is
        begin
            for i in 0 to 255 loop
                send_byte(std_logic_vector(to_unsigned(v(i) mod 256, 8)));
                send_byte(std_logic_vector(to_unsigned(v(i) / 256, 8)));
            end loop;
        end procedure;

        -- wait until n more bytes have arrived (or fail after a long timeout)
        procedure wait_bytes(n : in integer; what : in string) is
        begin
            if rxq_wr < base + n then
                wait until rxq_wr >= base + n for 400 ms;
            end if;
            if rxq_wr < base + n then
                report what & ": timeout waiting for " & integer'image(n) &
                       " bytes, got " & integer'image(rxq_wr - base) severity error;
                errors <= errors + 1;
            end if;
        end procedure;

        procedure expect_status(s : in std_logic_vector(7 downto 0); what : in string) is
        begin
            wait_bytes(1, what);
            if rxq(base) /= s then
                report what & ": wrong status byte, got " & integer'image(to_integer(unsigned(rxq(base)))) severity error;
                errors <= errors + 1;
            end if;
            base := base + 1;
        end procedure;

        procedure expect_poly(e : in int_arr; what : in string) is
            variable bad : integer := 0;
            variable val : integer;
        begin
            wait_bytes(512, what);
            for i in 0 to 255 loop
                val := to_integer(unsigned(rxq(base + 2*i))) +
                       256 * to_integer(unsigned(rxq(base + 2*i + 1)));
                if val /= e(i) then
                    if bad < 4 then
                        report what & " mismatch @" & integer'image(i) &
                               " got " & integer'image(val) &
                               " exp " & integer'image(e(i)) severity error;
                    end if;
                    bad := bad + 1;
                end if;
            end loop;
            base := base + 512;
            if bad = 0 then report what & " OK"; end if;
            errors <= errors + bad;
        end procedure;

        -- no unexpected bytes pending
        procedure expect_quiet(what : in string) is
        begin
            wait for 30 * BIT_T;
            if rxq_wr /= base then
                report what & ": unexpected extra bytes: " &
                       integer'image(rxq_wr - base) severity error;
                errors <= errors + 1;
                base := rxq_wr;
            end if;
        end procedure;
    begin
        btnC <= '1';
        wait for 40 * CLK_P;
        btnC <= '0';
        wait for 20 * CLK_P;

        -- 1. ping --------------------------------------------------------
        send_byte(x"A0");
        expect_status(ACK, "ping");
        expect_quiet("ping");

        for i in 0 to 255 loop rnd(orig(i)); end loop;
        orig(0) := 0; orig(1) := Q_MOD-1; orig(255) := Q_MOD-1;

        -- 2. LOAD + NTT + READ in one command ---------------------------
        send_byte(x"AB"); send_poly(orig);
        expect_status(ACK, "AB status");
        expect_poly(golden_ntt(orig), "AB forward NTT");
        expect_quiet("AB");

        -- 3. LOAD + INTT + READ of the NTT result -> round trip ---------
        exp_v := golden_ntt(orig);
        send_byte(x"AF"); send_poly(exp_v);
        expect_status(ACK, "AF status");
        expect_poly(orig, "AF inverse NTT roundtrip");
        expect_quiet("AF");

        -- 4. separate commands: LOAD, RUN fwd, READ, RUN inv, READ ------
        for i in 0 to 255 loop rnd(vec(i)); end loop;
        send_byte(x"A1"); send_poly(vec);
        expect_status(ACK, "A1 load");
        send_byte(x"A2");
        expect_status(ACK, "A2 run NTT");
        send_byte(x"A8");
        expect_status(ACK, "A8 status");
        expect_poly(golden_ntt(vec), "A8 read after NTT");
        send_byte(x"A6");                               -- INTT back in place
        expect_status(ACK, "A6 run INTT");
        send_byte(x"A8");
        expect_status(ACK, "A8 status 2");
        expect_poly(vec, "A8 read after INTT");
        -- LOAD + RUN without READ, then read
        send_byte(x"A7"); send_poly(vec);               -- load + INTT
        expect_status(ACK, "A7 status");
        send_byte(x"A8");
        expect_status(ACK, "A8 status 3");
        expect_poly(golden_intt(vec), "A7 load+INTT, then read");
        expect_quiet("sequence");

        -- 5. out-of-range coefficient -> NAK, then data invalid ----------
        vec := orig;
        vec(100) := Q_MOD;                              -- not reduced
        send_byte(x"AB"); send_poly(vec);
        expect_status(NAK, "bad coefficient");
        send_byte(x"A8");
        expect_status(NAK, "read after failed load");
        send_byte(x"A2");
        expect_status(NAK, "run after failed load");
        wait for 5 * CLK_P;
        assert led(2) = '1' report "data-invalid LED not set" severity error;
        send_byte(x"A0");
        expect_status(ACK, "ping while data invalid");
        send_byte(x"AB"); send_poly(orig);              -- good load clears the flag
        expect_status(ACK, "recover status");
        expect_poly(golden_ntt(orig), "recover NTT");
        expect_quiet("recover");

        -- 6. bad commands --------------------------------------------------
        send_byte(x"55");
        expect_status(NAK, "unknown command");
        send_byte(x"A4");                               -- INVERSE without RUN
        expect_status(NAK, "inverse without run");
        send_byte(x"A0");
        expect_status(ACK, "ping after errors");
        expect_quiet("bad commands");

        -- 7. timeout in the middle of a LOAD ------------------------------
        send_byte(x"A1");
        for i in 0 to 9 loop send_byte(x"00"); end loop;   -- only 10 of 512 bytes
        expect_status(NAK, "load timeout");
        send_byte(x"A0");
        expect_status(ACK, "ping after timeout");
        send_byte(x"AB"); send_poly(orig);
        expect_status(ACK, "status after timeout recover");
        expect_poly(golden_ntt(orig), "NTT after timeout recover");
        expect_quiet("timeout");

        if errors = 0 and mon_err = 0 then report "ALL UART TESTS PASSED";
        else report "FAILED: " & integer'image(errors + mon_err) & " errors" severity failure; end if;
        finished <= true;
        wait;
    end process;

end architecture;