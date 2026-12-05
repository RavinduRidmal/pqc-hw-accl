-------------------------------------------------------------------------------
-- ntt_uart_rx.vhd
-- 8N1 UART receiver. Samples every bit in the middle of its bit period.
--   valid      : one-clock pulse, 'data' holds the received byte
--   frame_err  : one-clock pulse when the stop bit was not '1' (byte dropped)
-- The serial input is passed through a 2-flop synchroniser.
-- CLKS_PER_BIT = clock frequency / baud rate (must be >= 4).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_rx is
    generic (
        CLKS_PER_BIT : integer := 868
    );
    port (
        clk       : in  std_logic;
        rst       : in  std_logic;
        rx        : in  std_logic;
        data      : out std_logic_vector(7 downto 0);
        valid     : out std_logic;
        frame_err : out std_logic
    );
end entity uart_rx;

architecture rtl of uart_rx is

    type state_t is (R_IDLE, R_START, R_DATA, R_STOP, R_RECOVER);
    signal state   : state_t := R_IDLE;

    signal rx_s1, rx_s2 : std_logic := '1';
    signal cnt     : integer range 0 to CLKS_PER_BIT-1 := 0;
    signal bit_idx : integer range 0 to 7 := 0;
    signal shreg   : std_logic_vector(7 downto 0) := (others => '0');

begin

    process(clk)
    begin
        if rising_edge(clk) then
            rx_s1     <= rx;
            rx_s2     <= rx_s1;
            valid     <= '0';
            frame_err <= '0';

            if rst = '1' then
                state   <= R_IDLE;
                cnt     <= 0;
                bit_idx <= 0;
            else
                case state is

                    when R_IDLE =>
                        cnt     <= 0;
                        bit_idx <= 0;
                        if rx_s2 = '0' then            -- falling edge: start bit
                            state <= R_START;
                        end if;

                    when R_START =>
                        -- wait half a bit, then confirm the start bit is still low
                        if cnt = (CLKS_PER_BIT/2) - 1 then
                            cnt <= 0;
                            if rx_s2 = '0' then
                                state <= R_DATA;
                            else
                                state <= R_IDLE;        -- glitch
                            end if;
                        else
                            cnt <= cnt + 1;
                        end if;

                    when R_DATA =>
                        if cnt = CLKS_PER_BIT - 1 then
                            cnt   <= 0;
                            shreg <= rx_s2 & shreg(7 downto 1);   -- LSB first
                            if bit_idx = 7 then
                                state <= R_STOP;
                            else
                                bit_idx <= bit_idx + 1;
                            end if;
                        else
                            cnt <= cnt + 1;
                        end if;

                    when R_STOP =>
                        if cnt = CLKS_PER_BIT - 1 then
                            cnt <= 0;
                            if rx_s2 = '1' then
                                data  <= shreg;
                                valid <= '1';
                                state <= R_IDLE;
                            else
                                frame_err <= '1';
                                state     <= R_RECOVER;
                            end if;
                        else
                            cnt <= cnt + 1;
                        end if;

                    when R_RECOVER =>
                        -- framing error / break: wait for the line to go high again
                        if rx_s2 = '1' then
                            state <= R_IDLE;
                        end if;

                end case;
            end if;
        end if;
    end process;

end architecture rtl;