-------------------------------------------------------------------------------
-- coeff_ram_wide.vhd
-- True dual-port synchronous RAM, 32 rows x 4 cells x 13b, read-first.
-- Every port reads/writes a whole row (4 cells) and has one write enable per
-- cell. One instance holds the even-indexed coefficients, one the odd-indexed.
--   coefficient i : ram = i(0), cell = i(2 downto 1), row = i(7 downto 3)
--
-- Implementation: one independent 32 x 13 true dual-port memory per cell
-- (mem0..mem3), each with exactly one write enable per port, written in the
-- same style as coeff_ram.vhd. Both ports can write, so this must map to
-- BLOCK RAM (distributed RAM has only one write port; forcing it makes Vivado
-- build duplicated registers -> DRC MDRV-1 multiple drivers). One RAMB18 per
-- cell, 4 per instance.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity coeff_ram_wide is
    port (
        clk     : in  std_logic;
        we_a    : in  std_logic_vector(3 downto 0);   -- per-cell write enable
        addr_a  : in  unsigned(4 downto 0);
        wdata_a : in  row_t;
        rdata_a : out row_t;
        we_b    : in  std_logic_vector(3 downto 0);
        addr_b  : in  unsigned(4 downto 0);
        wdata_b : in  row_t;
        rdata_b : out row_t
    );
end entity coeff_ram_wide;

architecture rtl of coeff_ram_wide is
    type cell_ram_t is array (0 to 31) of coeff_t;

    shared variable mem0 : cell_ram_t := (others => (others => '0'));
    shared variable mem1 : cell_ram_t := (others => (others => '0'));
    shared variable mem2 : cell_ram_t := (others => (others => '0'));
    shared variable mem3 : cell_ram_t := (others => (others => '0'));

    attribute ram_style : string;
    attribute ram_style of mem0 : variable is "block";
    attribute ram_style of mem1 : variable is "block";
    attribute ram_style of mem2 : variable is "block";
    attribute ram_style of mem3 : variable is "block";
begin

    -- port A, cell 0
    process(clk)
    begin
        if rising_edge(clk) then
            rdata_a(0) <= mem0(to_integer(addr_a));          -- read first ...
            if we_a(0) = '1' then
                mem0(to_integer(addr_a)) := wdata_a(0);      -- ... then write
            end if;
        end if;
    end process;

    -- port A, cell 1
    process(clk)
    begin
        if rising_edge(clk) then
            rdata_a(1) <= mem1(to_integer(addr_a));
            if we_a(1) = '1' then
                mem1(to_integer(addr_a)) := wdata_a(1);
            end if;
        end if;
    end process;

    -- port A, cell 2
    process(clk)
    begin
        if rising_edge(clk) then
            rdata_a(2) <= mem2(to_integer(addr_a));
            if we_a(2) = '1' then
                mem2(to_integer(addr_a)) := wdata_a(2);
            end if;
        end if;
    end process;

    -- port A, cell 3
    process(clk)
    begin
        if rising_edge(clk) then
            rdata_a(3) <= mem3(to_integer(addr_a));
            if we_a(3) = '1' then
                mem3(to_integer(addr_a)) := wdata_a(3);
            end if;
        end if;
    end process;

    -- port B, cell 0
    process(clk)
    begin
        if rising_edge(clk) then
            rdata_b(0) <= mem0(to_integer(addr_b));
            if we_b(0) = '1' then
                mem0(to_integer(addr_b)) := wdata_b(0);
            end if;
        end if;
    end process;

    -- port B, cell 1
    process(clk)
    begin
        if rising_edge(clk) then
            rdata_b(1) <= mem1(to_integer(addr_b));
            if we_b(1) = '1' then
                mem1(to_integer(addr_b)) := wdata_b(1);
            end if;
        end if;
    end process;

    -- port B, cell 2
    process(clk)
    begin
        if rising_edge(clk) then
            rdata_b(2) <= mem2(to_integer(addr_b));
            if we_b(2) = '1' then
                mem2(to_integer(addr_b)) := wdata_b(2);
            end if;
        end if;
    end process;

    -- port B, cell 3
    process(clk)
    begin
        if rising_edge(clk) then
            rdata_b(3) <= mem3(to_integer(addr_b));
            if we_b(3) = '1' then
                mem3(to_integer(addr_b)) := wdata_b(3);
            end if;
        end if;
    end process;

end architecture rtl;