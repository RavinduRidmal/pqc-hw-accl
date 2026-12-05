-------------------------------------------------------------------------------
-- ntt_uart_top.vhd
--
--   RsRx / RsTx : USB-UART (FTDI), 8N1, BAUD (default 115200)
--   btnC        : reset (synchronised; a power-on reset is also generated)
--   led(0)      : NTT core busy        led(1) : last transform done
--   led(2)      : stored data invalid  led(3) : UART RX activity
--   led(4)      : UART TX activity

-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity ntt_uart_top is
    generic (
        CLK_FREQ_HZ  : integer := 100_000_000;
        BAUD         : integer := 115_200;
        TIMEOUT_CLKS : integer := 50_000_000   -- 0.5 s at 100 MHz
    );
    port (
        clk   : in  std_logic;
        btnC  : in  std_logic;
        RsRx  : in  std_logic;
        RsTx  : out std_logic;
        led   : out std_logic_vector(4 downto 0)
    );
end entity ntt_uart_top;

architecture rtl of ntt_uart_top is

    constant CLKS_PER_BIT : integer := CLK_FREQ_HZ / BAUD;

    -- reset: power-on hold + synchronised button
    signal por_cnt  : unsigned(3 downto 0) := (others => '0');
    signal btn_s1, btn_s2 : std_logic := '1';
    signal rst      : std_logic := '1';

    -- UART
    signal rx_valid, rx_ferr : std_logic;
    signal rx_data  : std_logic_vector(7 downto 0);
    signal tx_valid, tx_ready : std_logic;
    signal tx_data  : std_logic_vector(7 downto 0);
    signal tx_line  : std_logic;

    -- ntt_core
    signal ext_we    : std_logic;
    signal ext_addr  : unsigned(7 downto 0);
    signal ext_wdata, ext_rdata : coeff_t;
    signal ntt_start, ntt_inv, ntt_busy, ntt_done : std_logic;
    signal data_bad  : std_logic;

    -- LED activity stretchers
    signal rx_act, tx_act : unsigned(21 downto 0) := (others => '0');
    signal tx_line_d : std_logic := '1';

begin

    RsTx <= tx_line;

    ---------------------------------------------------------------------
    -- Reset
    ---------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            btn_s1 <= btnC;
            btn_s2 <= btn_s1;
            if por_cnt /= "1111" then
                por_cnt <= por_cnt + 1;
                rst     <= '1';
            else
                rst     <= btn_s2;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------
    -- UART
    ---------------------------------------------------------------------
    u_rx : entity work.uart_rx
        generic map (CLKS_PER_BIT => CLKS_PER_BIT)
        port map (clk => clk, rst => rst, rx => RsRx,
                  data => rx_data, valid => rx_valid, frame_err => rx_ferr);

    u_tx : entity work.uart_tx
        generic map (CLKS_PER_BIT => CLKS_PER_BIT)
        port map (clk => clk, rst => rst, tx_valid => tx_valid,
                  tx_data => tx_data, tx_ready => tx_ready, tx => tx_line);

    ---------------------------------------------------------------------
    -- Command bridge
    ---------------------------------------------------------------------
    u_ctrl : entity work.ntt_uart_ctrl
        generic map (TIMEOUT_CLKS => TIMEOUT_CLKS)
        port map (
            clk => clk, rst => rst,
            rx_valid => rx_valid, rx_data => rx_data,
            tx_valid => tx_valid, tx_data => tx_data, tx_ready => tx_ready,
            ext_we => ext_we, ext_addr => ext_addr,
            ext_wdata => ext_wdata, ext_rdata => ext_rdata,
            ntt_start => ntt_start, ntt_inv => ntt_inv,
            ntt_busy => ntt_busy, ntt_done => ntt_done,
            data_bad => data_bad
        );

    ---------------------------------------------------------------------
    -- NTT core
    ---------------------------------------------------------------------
    u_core : entity work.ntt_core
        port map (
            clk => clk, rst => rst,
            ext_we => ext_we, ext_addr => ext_addr,
            ext_wdata => ext_wdata, ext_rdata => ext_rdata,
            start => ntt_start, inverse => ntt_inv,
            busy => ntt_busy, done => ntt_done
        );

    ---------------------------------------------------------------------
    -- Status LEDs
    ---------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            tx_line_d <= tx_line;
            if rx_valid = '1' or rx_ferr = '1' then
                rx_act <= (others => '1');
            elsif rx_act /= 0 then
                rx_act <= rx_act - 1;
            end if;
            if tx_line_d = '1' and tx_line = '0' then
                tx_act <= (others => '1');
            elsif tx_act /= 0 then
                tx_act <= tx_act - 1;
            end if;
        end if;
    end process;

    led(0) <= ntt_busy;
    led(1) <= ntt_done;
    led(2) <= data_bad;
    led(3) <= '1' when rx_act /= 0 else '0';
    led(4) <= '1' when tx_act /= 0 else '0';

end architecture rtl;