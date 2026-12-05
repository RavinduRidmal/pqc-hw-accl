-------------------------------------------------------------------------------
-- uart_tx.vhd
-- 8N1 UART transmitter with a valid/ready handshake:
--   a byte is accepted on the clock edge where tx_valid = '1' and
--   tx_ready = '1'. tx_ready is high only while the transmitter is idle.
-- CLKS_PER_BIT = clock frequency / baud rate.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_tx is
    generic (
        CLKS_PER_BIT : integer := 868
    );
    port (
        clk      : in  std_logic;
        rst      : in  std_logic;
        tx_valid : in  std_logic;
        tx_data  : in  std_logic_vector(7 downto 0);
        tx_ready : out std_logic;
        tx       : out std_logic
    );
end entity uart_tx;

architecture rtl of uart_tx is

    type state_t is (T_IDLE, T_BUSY);
    signal state : state_t := T_IDLE;

    signal cnt    : integer range 0 to CLKS_PER_BIT-1 := 0;
    signal nbits  : integer range 0 to 9 := 0;       -- bit periods completed
    signal shreg  : std_logic_vector(8 downto 0) := (others => '1'); -- stop & data
    signal tx_r   : std_logic := '1';

begin

    tx       <= tx_r;
    tx_ready <= '1' when state = T_IDLE else '0';

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state <= T_IDLE;
                tx_r  <= '1';
                cnt   <= 0;
                nbits <= 0;
            else
                case state is

                    when T_IDLE =>
                        tx_r <= '1';
                        cnt  <= 0;
                        if tx_valid = '1' then
                            shreg <= '1' & tx_data;
                            tx_r  <= '0';              -- start bit
                            nbits <= 0;
                            state <= T_BUSY;
                        end if;

                    when T_BUSY =>
                        if cnt = CLKS_PER_BIT - 1 then
                            cnt <= 0;
                            if nbits = 9 then          -- stop bit finished
                                state <= T_IDLE;
                            else
                                tx_r  <= shreg(0);     -- d0..d7, then stop bit
                                shreg <= '1' & shreg(8 downto 1);
                                nbits <= nbits + 1;
                            end if;
                        else
                            cnt <= cnt + 1;
                        end if;

                end case;
            end if;
        end if;
    end process;

end architecture rtl;