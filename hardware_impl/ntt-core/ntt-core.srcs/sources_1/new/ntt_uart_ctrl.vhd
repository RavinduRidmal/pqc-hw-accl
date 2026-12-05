-------------------------------------------------------------------------------
-- ntt_uart_ctrl.vhd
-- UART command bridge for ntt_core. A host (PC running the ML-KEM software)
-- loads a polynomial, runs a forward / inverse NTT on the FPGA and reads the
-- result back.
--
-- Protocol (binary, host-initiated, half-duplex, every command gets a reply)
--
--   command byte = 0xA0 | flags
--       bit 0  LOAD     host sends 512 bytes next: 256 coefficients, 16-bit
--                       little-endian, index 0 first, each value 0..3328
--       bit 1  RUN      run a transform on the data held in the core
--       bit 2  INVERSE  with RUN: 0 = forward NTT, 1 = inverse NTT
--       bit 3  READ     after the status byte the FPGA returns 512 bytes
--                       (same format as LOAD)
--   Examples: A0 ping | A1 load | A2 NTT | A6 INTT | A8 read
--             AB load + NTT + read | AF load + INTT + read
--
--   Reply: status byte, 0x06 = ACK, 0x15 = NAK, then (ACK and READ) 512 data
--   bytes. NAK causes: unknown command byte, INVERSE without RUN, a coefficient
--   >= 3329 in a LOAD (the whole 512 bytes are still consumed), a timeout in
--   the middle of a LOAD, or RUN / READ requested while the stored data is
--   invalid (previous LOAD failed). A later successful LOAD clears that state.
--
-- Sequence inside one command: LOAD -> RUN -> status byte -> READ.
-- The bridge only touches the core's external port while the core is idle.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity ntt_uart_ctrl is
    generic (
        TIMEOUT_CLKS : integer := 50_000_000   -- max wait for a byte / the core
    );
    port (
        clk       : in  std_logic;
        rst       : in  std_logic;

        -- UART receiver
        rx_valid  : in  std_logic;
        rx_data   : in  std_logic_vector(7 downto 0);

        -- UART transmitter (valid / ready)
        tx_valid  : out std_logic;
        tx_data   : out std_logic_vector(7 downto 0);
        tx_ready  : in  std_logic;

        -- ntt_core
        ext_we    : out std_logic;
        ext_addr  : out unsigned(7 downto 0);
        ext_wdata : out coeff_t;
        ext_rdata : in  coeff_t;
        ntt_start : out std_logic;
        ntt_inv   : out std_logic;
        ntt_busy  : in  std_logic;
        ntt_done  : in  std_logic;

        data_bad  : out std_logic    -- '1' while the stored polynomial is invalid
    );
end entity ntt_uart_ctrl;

architecture rtl of ntt_uart_ctrl is

    -- the transform itself takes <= 6913 clocks; this bound only catches a hung core
    constant RUN_TIMEOUT : integer := 100_000;
    function max_i(a, b : integer) return integer is
    begin
        if a > b then return a; else return b; end if;
    end function;
    constant CNT_MAX : integer := max_i(TIMEOUT_CLKS, RUN_TIMEOUT);

    constant ACK : std_logic_vector(7 downto 0) := x"06";
    constant NAK : std_logic_vector(7 downto 0) := x"15";

    type state_t is (S_IDLE,
                     S_LD_LO, S_LD_HI, S_LD_WR, S_DISPATCH,
                     S_RUN_START, S_RUN_WAIT_BUSY, S_RUN_WAIT_DONE,
                     S_STATUS, S_TX_WAIT,
                     S_RD_ADDR, S_RD_WAIT, S_RD_CAP, S_RD_LO, S_RD_HI, S_RD_NEXT);
    signal state     : state_t := S_IDLE;
    signal ret_state : state_t := S_IDLE;

    signal f_load, f_run, f_inv, f_read : std_logic := '0';
    signal ok     : std_logic := '1';     -- status to report
    signal bad    : std_logic := '0';     -- stored data invalid

    signal idx    : integer range 0 to 255 := 0;
    signal lo_b   : std_logic_vector(7 downto 0) := (others => '0');
    signal rd_val : coeff_t := (others => '0');
    signal to_cnt : integer range 0 to CNT_MAX := 0;

    signal tx_valid_r : std_logic := '0';
    signal tx_data_r  : std_logic_vector(7 downto 0) := (others => '0');
    signal ext_we_r   : std_logic := '0';
    signal ext_addr_r : unsigned(7 downto 0) := (others => '0');
    signal ext_wd_r   : coeff_t := (others => '0');
    signal start_r    : std_logic := '0';
    signal inv_r      : std_logic := '0';

begin

    tx_valid  <= tx_valid_r;
    tx_data   <= tx_data_r;
    ext_we    <= ext_we_r;
    ext_addr  <= ext_addr_r;
    ext_wdata <= ext_wd_r;
    ntt_start <= start_r;
    ntt_inv   <= inv_r;
    data_bad  <= bad;

    process(clk)
        variable w : std_logic_vector(15 downto 0);
        variable v : unsigned(15 downto 0);
        variable is_timeout : boolean;      -- host byte timeout
        variable is_run_to  : boolean;      -- core did not finish
    begin
        if rising_edge(clk) then
            -- defaults: strobes last exactly one cycle
            ext_we_r <= '0';
            start_r  <= '0';

            if rst = '1' then
                state      <= S_IDLE;
                ret_state  <= S_IDLE;
                f_load     <= '0';
                f_run      <= '0';
                f_inv      <= '0';
                f_read     <= '0';
                ok         <= '1';
                bad        <= '0';
                idx        <= 0;
                to_cnt     <= 0;
                tx_valid_r <= '0';
                inv_r      <= '0';
            else
                is_timeout := (to_cnt >= TIMEOUT_CLKS);
                is_run_to  := (to_cnt >= RUN_TIMEOUT);

                case state is

                    ---------------------------------------------------------
                    -- Command decode
                    ---------------------------------------------------------
                    when S_IDLE =>
                        to_cnt <= 0;
                        idx    <= 0;
                        if rx_valid = '1' then
                            f_load <= rx_data(0);
                            f_run  <= rx_data(1);
                            f_inv  <= rx_data(2);
                            f_read <= rx_data(3);
                            ok     <= '1';
                            if rx_data(7 downto 4) /= x"A" then
                                ok <= '0'; f_read <= '0'; state <= S_STATUS;      -- unknown command
                            elsif rx_data(2) = '1' and rx_data(1) = '0' then
                                ok <= '0'; f_read <= '0'; state <= S_STATUS;      -- INVERSE without RUN
                            elsif rx_data(0) = '1' then
                                bad   <= '0';                                      -- fresh load
                                state <= S_LD_LO;
                            elsif rx_data(1) = '1' or rx_data(3) = '1' then
                                state <= S_DISPATCH;
                            else
                                state <= S_STATUS;                                 -- ping
                            end if;
                        end if;

                    ---------------------------------------------------------
                    -- LOAD: 256 x (low byte, high byte)
                    ---------------------------------------------------------
                    when S_LD_LO =>
                        if rx_valid = '1' then
                            lo_b   <= rx_data;
                            to_cnt <= 0;
                            state  <= S_LD_HI;
                        elsif is_timeout then
                            bad <= '1'; ok <= '0'; f_read <= '0'; state <= S_STATUS;
                        else
                            to_cnt <= to_cnt + 1;
                        end if;

                    when S_LD_HI =>
                        if rx_valid = '1' then
                            w := rx_data & lo_b;
                            v := unsigned(w);
                            if v < to_unsigned(Q_MOD, 16) then
                                ext_wd_r <= std_logic_vector(v(CW-1 downto 0));
                            else
                                ext_wd_r <= (others => '0');   -- keep RAM in range
                                bad      <= '1';
                            end if;
                            ext_addr_r <= to_unsigned(idx, 8);
                            ext_we_r   <= '1';
                            to_cnt     <= 0;
                            state      <= S_LD_WR;
                        elsif is_timeout then
                            bad <= '1'; ok <= '0'; f_read <= '0'; state <= S_STATUS;
                        else
                            to_cnt <= to_cnt + 1;
                        end if;

                    when S_LD_WR =>
                        -- ext_we_r is high during this cycle: the RAM writes at its end
                        if idx = 255 then
                            state <= S_DISPATCH;
                        else
                            idx   <= idx + 1;
                            state <= S_LD_LO;
                        end if;

                    ---------------------------------------------------------
                    -- Decide what follows a LOAD (or a RUN / READ command)
                    ---------------------------------------------------------
                    when S_DISPATCH =>
                        to_cnt <= 0;
                        if bad = '1' then
                            ok <= '0'; f_read <= '0'; state <= S_STATUS;
                        elsif f_run = '1' then
                            state <= S_RUN_START;
                        else
                            state <= S_STATUS;
                        end if;

                    ---------------------------------------------------------
                    -- RUN
                    ---------------------------------------------------------
                    when S_RUN_START =>
                        inv_r   <= f_inv;
                        start_r <= '1';
                        to_cnt  <= 0;
                        state   <= S_RUN_WAIT_BUSY;

                    when S_RUN_WAIT_BUSY =>
                        -- 'done' is still high from the previous run until the
                        -- core goes busy, so wait for busy first
                        if ntt_busy = '1' then
                            to_cnt <= 0;
                            state  <= S_RUN_WAIT_DONE;
                        elsif is_run_to then
                            ok <= '0'; f_read <= '0'; state <= S_STATUS;
                        else
                            to_cnt <= to_cnt + 1;
                        end if;

                    when S_RUN_WAIT_DONE =>
                        if ntt_busy = '0' and ntt_done = '1' then
                            state <= S_STATUS;
                        elsif is_run_to then
                            ok <= '0'; f_read <= '0'; state <= S_STATUS;
                        else
                            to_cnt <= to_cnt + 1;
                        end if;

                    ---------------------------------------------------------
                    -- Status byte, then optional READ
                    ---------------------------------------------------------
                    when S_STATUS =>
                        if ok = '1' then
                            tx_data_r <= ACK;
                        else
                            tx_data_r <= NAK;
                        end if;
                        tx_valid_r <= '1';
                        idx        <= 0;
                        if ok = '1' and f_read = '1' then
                            ret_state <= S_RD_ADDR;
                        else
                            ret_state <= S_IDLE;
                        end if;
                        state <= S_TX_WAIT;

                    -- the byte is taken on the edge where tx_valid and tx_ready are both high
                    when S_TX_WAIT =>
                        if tx_ready = '1' then
                            tx_valid_r <= '0';
                            state      <= ret_state;
                        end if;

                    ---------------------------------------------------------
                    -- READ: 256 x (low byte, high byte)
                    ---------------------------------------------------------
                    when S_RD_ADDR =>
                        ext_addr_r <= to_unsigned(idx, 8);
                        state      <= S_RD_WAIT;

                    when S_RD_WAIT =>
                        state <= S_RD_CAP;           -- RAM read latency

                    when S_RD_CAP =>
                        rd_val <= ext_rdata;
                        state  <= S_RD_LO;

                    when S_RD_LO =>
                        tx_data_r  <= rd_val(7 downto 0);
                        tx_valid_r <= '1';
                        ret_state  <= S_RD_HI;
                        state      <= S_TX_WAIT;

                    when S_RD_HI =>
                        tx_data_r  <= "000" & rd_val(CW-1 downto 8);
                        tx_valid_r <= '1';
                        ret_state  <= S_RD_NEXT;
                        state      <= S_TX_WAIT;

                    when S_RD_NEXT =>
                        if idx = 255 then
                            state <= S_IDLE;
                        else
                            idx   <= idx + 1;
                            state <= S_RD_ADDR;
                        end if;

                end case;
            end if;
        end if;
    end process;

end architecture rtl;