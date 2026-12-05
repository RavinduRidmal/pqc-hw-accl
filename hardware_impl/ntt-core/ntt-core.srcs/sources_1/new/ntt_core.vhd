-------------------------------------------------------------------------------
-- ntt_core.vhd
-- 256-point forward / inverse NTT core for ML-KEM (mod 3329) built around
-- EIGHT butterfly units (4 x butterfly_2x) and two wide row RAMs.
-- FIPS 203 Alg. 9 (NTT) and Alg. 10 (NTT^-1).
--
-- Memory: two dual-port RAMs (coeff_ram_wide), 32 rows x 4 cells x 13 b.
--     coefficient i : RAM = i(0)  (0 = even RAM "e", 1 = odd RAM "o")
--                     cell = i(2 downto 1)
--                     row  = i(7 downto 3)
--     Port A reads/writes row p, port B row p'.
--
-- Operand registers (captured from the RAM read data, one per cell):
--     ea0..ea3 : even RAM, port A     oa0..oa3 : odd RAM, port A
--     eb0..eb3 : even RAM, port B     ob0..ob3 : odd RAM, port B
--
-- Three iteration modes (mode_c):
--   0  len >= 8 : port A row p, port B row p+h (h = len/8 rows).
--                 slot n pairs  ea/oa cell c  with  eb/ob cell c. One zeta.
--   1  len == 4 : port A row p, port B row p+1. Cell c pairs with cell c+2.
--                 zetas: row p -> k, row p+1 -> k+1 (inverse: k, k-1)
--   2  len == 2 : port A row p, port B row p+1. Cell pairs (0,1) and (2,3).
--                 zetas: k, k+1 (row p) and k+2, k+3 (row p+1)
--                 (inverse: k, k-1, k-2, k-3)
--
-- Slot / operand table (slots 2m and 2m+1 share a zeta -> butterfly_2x #m)
--          mode 0         mode 1         mode 2
--   slot   a    b         a    b         a    b
--    0    ea0  eb0       ea0  ea2       ea0  ea1
--    1    ea1  eb1       ea1  ea3       oa0  oa1
--    2    ea2  eb2       oa0  oa2       ea2  ea3
--    3    ea3  eb3       oa1  oa3       oa2  oa3
--    4    oa0  ob0       eb0  eb2       eb0  eb1
--    5    oa1  ob1       eb1  eb3       ob0  ob1
--    6    oa2  ob2       ob0  ob2       eb2  eb3
--    7    oa3  ob3       ob1  ob3       ob2  ob3
-- Results (a', b') are written back to the same cells they were read from.
--
-- Forward (inverse = '0'): CT butterflies, len = 128 .. 2, zetas k = 1 .. 127
-- Inverse (inverse = '1'): GS butterflies, len = 2 .. 128, zetas k = 127 .. 1,
--                          then a scaling pass multiplying by 128^-1 = 3303
--                          (same butterflies: a = 0, zeta = N_INV).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity ntt_core is
    port (
        clk      : in  std_logic;
        rst      : in  std_logic;

        -- external load / readback interface (only serviced while idle)
        ext_we    : in  std_logic;
        ext_addr  : in  unsigned(7 downto 0);
        ext_wdata : in  coeff_t;
        ext_rdata : out coeff_t;     -- valid one cycle after ext_addr

        start    : in  std_logic;    -- pulse to begin transform
        inverse  : in  std_logic;    -- sampled on start: '0' NTT, '1' NTT^-1
        busy     : out std_logic;
        done     : out std_logic     -- level, stays high until next 'start'
    );
end entity ntt_core;

architecture rtl of ntt_core is

    ---------------------------------------------------------------------
    -- Coefficient RAMs: e = even indices, o = odd indices
    ---------------------------------------------------------------------
    signal e_addr_a, e_addr_b, o_addr_a, o_addr_b : unsigned(4 downto 0);
    signal e_we_a, e_we_b, o_we_a, o_we_b         : std_logic_vector(3 downto 0);
    signal e_wd_a, e_wd_b, o_wd_a, o_wd_b         : row_t;
    signal e_rd_a, e_rd_b, o_rd_a, o_rd_b         : row_t;

    -- internal access (shared row addresses, shared write enables)
    signal int_addr_a, int_addr_b : unsigned(4 downto 0) := (others => '0');
    signal int_we_a, int_we_b     : std_logic := '0';
    signal int_we_a_v, int_we_b_v : std_logic_vector(3 downto 0);
    signal addr_b_calc            : unsigned(4 downto 0);   -- row address for port B

    -- external write enables (one per cell)
    signal ext_hit0, ext_hit1, ext_hit2, ext_hit3 : std_logic;
    signal ext_we_e, ext_we_o : std_logic_vector(3 downto 0);
    signal ext_sel_r : std_logic_vector(2 downto 0) := (others => '0'); -- aligned with read data

    ---------------------------------------------------------------------
    -- Butterflies: four butterfly_2x = eight slots
    ---------------------------------------------------------------------
    signal bf_valid_in  : std_logic := '0';
    signal bf_inv       : std_logic := '0';
    signal bf_vout0, bf_vout1, bf_vout2, bf_vout3 : std_logic;
    signal bf_valid_out : std_logic;

    signal zeta0, zeta1, zeta2, zeta3 : coeff_t;           -- one zeta per butterfly_2x
    signal zi0, zi1, zi2, zi3 : integer range 0 to 127;    -- zeta indices

    signal bf0_a_in, bf0_b_in, bf1_a_in, bf1_b_in : coeff_t := (others => '0');
    signal bf2_a_in, bf2_b_in, bf3_a_in, bf3_b_in : coeff_t := (others => '0');
    signal bf4_a_in, bf4_b_in, bf5_a_in, bf5_b_in : coeff_t := (others => '0');
    signal bf6_a_in, bf6_b_in, bf7_a_in, bf7_b_in : coeff_t := (others => '0');

    signal bf0_a_out, bf0_b_out, bf1_a_out, bf1_b_out : coeff_t;
    signal bf2_a_out, bf2_b_out, bf3_a_out, bf3_b_out : coeff_t;
    signal bf4_a_out, bf4_b_out, bf5_a_out, bf5_b_out : coeff_t;
    signal bf6_a_out, bf6_b_out, bf7_a_out, bf7_b_out : coeff_t;

    ---------------------------------------------------------------------
    -- Control FSM
    ---------------------------------------------------------------------
    type state_t is (S_IDLE, S_SET_ADDR, S_READ_WAIT, S_READ_CAPTURE,
                     S_BF_ISSUE, S_BF_WAIT, S_NEXT, S_DONE);
    signal state : state_t := S_IDLE;

    signal inv_mode : std_logic := '0';    -- latched 'inverse'
    signal scale_c  : std_logic := '0';    -- '1' during the final 128^-1 pass
    signal mode_c   : integer range 0 to 2 := 0;  -- 0: len>=8, 1: len=4, 2: len=2

    signal h_c  : integer range 1 to 16 := 16;    -- half length in rows (len/8), mode 0
    signal sp_c : integer range 0 to 31 := 0;     -- group start row, mode 0
    signal p_c  : integer range 0 to 31 := 0;     -- current row address (port A)
    signal k_c  : integer range 0 to 127 := 1;    -- zeta index

    -- captured operands
    signal ea0, ea1, ea2, ea3 : coeff_t := (others => '0');
    signal oa0, oa1, oa2, oa3 : coeff_t := (others => '0');
    signal eb0, eb1, eb2, eb3 : coeff_t := (others => '0');
    signal ob0, ob1, ob2, ob3 : coeff_t := (others => '0');

    -- write-back registers (butterfly outputs change every cycle, so latch them)
    signal wea0, wea1, wea2, wea3 : coeff_t := (others => '0');
    signal woa0, woa1, woa2, woa3 : coeff_t := (others => '0');
    signal web0, web1, web2, web3 : coeff_t := (others => '0');
    signal wob0, wob1, wob2, wob3 : coeff_t := (others => '0');

begin

    ---------------------------------------------------------------------
    -- Memory port muxing: external access only while S_IDLE (port A)
    ---------------------------------------------------------------------
    ext_hit0 <= '1' when ext_addr(2 downto 1) = "00" else '0';
    ext_hit1 <= '1' when ext_addr(2 downto 1) = "01" else '0';
    ext_hit2 <= '1' when ext_addr(2 downto 1) = "10" else '0';
    ext_hit3 <= '1' when ext_addr(2 downto 1) = "11" else '0';

    ext_we_e(0) <= ext_we and (not ext_addr(0)) and ext_hit0;
    ext_we_e(1) <= ext_we and (not ext_addr(0)) and ext_hit1;
    ext_we_e(2) <= ext_we and (not ext_addr(0)) and ext_hit2;
    ext_we_e(3) <= ext_we and (not ext_addr(0)) and ext_hit3;
    ext_we_o(0) <= ext_we and ext_addr(0) and ext_hit0;
    ext_we_o(1) <= ext_we and ext_addr(0) and ext_hit1;
    ext_we_o(2) <= ext_we and ext_addr(0) and ext_hit2;
    ext_we_o(3) <= ext_we and ext_addr(0) and ext_hit3;

    int_we_a_v <= (others => int_we_a);
    int_we_b_v <= (others => int_we_b);

    -- port A: external while idle, FSM otherwise
    e_addr_a <= ext_addr(7 downto 3) when state = S_IDLE else int_addr_a;
    o_addr_a <= ext_addr(7 downto 3) when state = S_IDLE else int_addr_a;
    e_we_a   <= ext_we_e when state = S_IDLE else int_we_a_v;
    o_we_a   <= ext_we_o when state = S_IDLE else int_we_a_v;

    e_wd_a(0) <= ext_wdata when state = S_IDLE else wea0;
    e_wd_a(1) <= ext_wdata when state = S_IDLE else wea1;
    e_wd_a(2) <= ext_wdata when state = S_IDLE else wea2;
    e_wd_a(3) <= ext_wdata when state = S_IDLE else wea3;
    o_wd_a(0) <= ext_wdata when state = S_IDLE else woa0;
    o_wd_a(1) <= ext_wdata when state = S_IDLE else woa1;
    o_wd_a(2) <= ext_wdata when state = S_IDLE else woa2;
    o_wd_a(3) <= ext_wdata when state = S_IDLE else woa3;

    -- port B: always internal
    e_addr_b <= int_addr_b;
    o_addr_b <= int_addr_b;
    e_we_b   <= int_we_b_v;
    o_we_b   <= int_we_b_v;

    e_wd_b(0) <= web0;
    e_wd_b(1) <= web1;
    e_wd_b(2) <= web2;
    e_wd_b(3) <= web3;
    o_wd_b(0) <= wob0;
    o_wd_b(1) <= wob1;
    o_wd_b(2) <= wob2;
    o_wd_b(3) <= wob3;

    -- readback: ext_sel_r = (cell, ram) of the address sent one clock ago
    with ext_sel_r select
        ext_rdata <= e_rd_a(0) when "000",
                     o_rd_a(0) when "001",
                     e_rd_a(1) when "010",
                     o_rd_a(1) when "011",
                     e_rd_a(2) when "100",
                     o_rd_a(2) when "101",
                     e_rd_a(3) when "110",
                     o_rd_a(3) when others;

    process(clk)
    begin
        if rising_edge(clk) then
            ext_sel_r <= std_logic_vector(ext_addr(2 downto 0));
        end if;
    end process;

    u_ram_e : entity work.coeff_ram_wide
        port map (
            clk => clk,
            we_a => e_we_a, addr_a => e_addr_a, wdata_a => e_wd_a, rdata_a => e_rd_a,
            we_b => e_we_b, addr_b => e_addr_b, wdata_b => e_wd_b, rdata_b => e_rd_b
        );

    u_ram_o : entity work.coeff_ram_wide
        port map (
            clk => clk,
            we_a => o_we_a, addr_a => o_addr_a, wdata_a => o_wd_a, rdata_a => o_rd_a,
            we_b => o_we_b, addr_b => o_addr_b, wdata_b => o_wd_b, rdata_b => o_rd_b
        );

    -- port B row address: p+h (mode 0), p+1 (modes 1,2), p (scaling, unused)
    addr_b_calc <= to_unsigned(p_c, 5)       when scale_c = '1' else
                   to_unsigned(p_c + h_c, 5) when mode_c = 0    else
                   to_unsigned(p_c + 1, 5);

    ---------------------------------------------------------------------
    -- Zeta indices, one per butterfly_2x
    --   mode 0 : k, k, k, k
    --   mode 1 : k, k, k+1, k+1      (inverse: k-1)
    --   mode 2 : k, k+1, k+2, k+3    (inverse: k-1, k-2, k-3)
    ---------------------------------------------------------------------
    zi0 <= k_c;

    zi1 <= k_c     when mode_c = 0 else
           k_c     when mode_c = 1 else
           k_c + 1 when inv_mode = '0' else
           k_c - 1;

    zi2 <= k_c     when mode_c = 0 else
           k_c + 1 when mode_c = 1 and inv_mode = '0' else
           k_c - 1 when mode_c = 1 else
           k_c + 2 when inv_mode = '0' else
           k_c - 2;

    zi3 <= k_c     when mode_c = 0 else
           k_c + 1 when mode_c = 1 and inv_mode = '0' else
           k_c - 1 when mode_c = 1 else
           k_c + 3 when inv_mode = '0' else
           k_c - 3;

    zeta0 <= to_coeff(N_INV) when scale_c = '1' else ZETAS(zi0);
    zeta1 <= to_coeff(N_INV) when scale_c = '1' else ZETAS(zi1);
    zeta2 <= to_coeff(N_INV) when scale_c = '1' else ZETAS(zi2);
    zeta3 <= to_coeff(N_INV) when scale_c = '1' else ZETAS(zi3);

    ---------------------------------------------------------------------
    -- Four butterfly_2x (eight butterflies)
    ---------------------------------------------------------------------
    u_bf2_0 : entity work.butterfly_2x
        port map (
            clk => clk, rst => rst, valid_in => bf_valid_in, inv => bf_inv,
            zeta_in => zeta0,
            a0_in => bf0_a_in, b0_in => bf0_b_in, a1_in => bf1_a_in, b1_in => bf1_b_in,
            valid_out => bf_vout0,
            a0_out => bf0_a_out, b0_out => bf0_b_out, a1_out => bf1_a_out, b1_out => bf1_b_out
        );

    u_bf2_1 : entity work.butterfly_2x
        port map (
            clk => clk, rst => rst, valid_in => bf_valid_in, inv => bf_inv,
            zeta_in => zeta1,
            a0_in => bf2_a_in, b0_in => bf2_b_in, a1_in => bf3_a_in, b1_in => bf3_b_in,
            valid_out => bf_vout1,
            a0_out => bf2_a_out, b0_out => bf2_b_out, a1_out => bf3_a_out, b1_out => bf3_b_out
        );

    u_bf2_2 : entity work.butterfly_2x
        port map (
            clk => clk, rst => rst, valid_in => bf_valid_in, inv => bf_inv,
            zeta_in => zeta2,
            a0_in => bf4_a_in, b0_in => bf4_b_in, a1_in => bf5_a_in, b1_in => bf5_b_in,
            valid_out => bf_vout2,
            a0_out => bf4_a_out, b0_out => bf4_b_out, a1_out => bf5_a_out, b1_out => bf5_b_out
        );

    u_bf2_3 : entity work.butterfly_2x
        port map (
            clk => clk, rst => rst, valid_in => bf_valid_in, inv => bf_inv,
            zeta_in => zeta3,
            a0_in => bf6_a_in, b0_in => bf6_b_in, a1_in => bf7_a_in, b1_in => bf7_b_in,
            valid_out => bf_vout3,
            a0_out => bf6_a_out, b0_out => bf6_b_out, a1_out => bf7_a_out, b1_out => bf7_b_out
        );

    bf_valid_out <= bf_vout0;   -- all instances have identical latency

    ---------------------------------------------------------------------
    -- Control FSM
    ---------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state       <= S_IDLE;
                inv_mode    <= '0';
                scale_c     <= '0';
                mode_c      <= 0;
                h_c         <= 16;
                sp_c        <= 0;
                p_c         <= 0;
                k_c         <= 1;
                busy        <= '0';
                done        <= '0';
                int_we_a    <= '0';
                int_we_b    <= '0';
                bf_valid_in <= '0';
                bf_inv      <= '0';
            else
                -- defaults each cycle
                int_we_a    <= '0';
                int_we_b    <= '0';
                bf_valid_in <= '0';

                case state is

                    when S_IDLE =>
                        busy <= '0';
                        if start = '1' then
                            done     <= '0';
                            busy     <= '1';
                            inv_mode <= inverse;
                            bf_inv   <= inverse;
                            scale_c  <= '0';
                            sp_c     <= 0;
                            p_c      <= 0;
                            if inverse = '0' then
                                mode_c <= 0;      -- len = 128 first
                                h_c    <= 16;
                                k_c    <= 1;
                            else
                                mode_c <= 2;      -- len = 2 first
                                h_c    <= 1;
                                k_c    <= 127;
                            end if;
                            state <= S_SET_ADDR;
                        end if;

                    when S_SET_ADDR =>
                        -- row addresses, identical for both RAMs
                        int_addr_a <= to_unsigned(p_c, 5);
                        int_addr_b <= addr_b_calc;
                        state <= S_READ_WAIT;

                    when S_READ_WAIT =>
                        -- address stable at the RAMs; read data valid next edge
                        state <= S_READ_CAPTURE;

                    when S_READ_CAPTURE =>
                        ea0 <= e_rd_a(0);  ea1 <= e_rd_a(1);  ea2 <= e_rd_a(2);  ea3 <= e_rd_a(3);
                        oa0 <= o_rd_a(0);  oa1 <= o_rd_a(1);  oa2 <= o_rd_a(2);  oa3 <= o_rd_a(3);
                        eb0 <= e_rd_b(0);  eb1 <= e_rd_b(1);  eb2 <= e_rd_b(2);  eb3 <= e_rd_b(3);
                        ob0 <= o_rd_b(0);  ob1 <= o_rd_b(1);  ob2 <= o_rd_b(2);  ob3 <= o_rd_b(3);
                        state <= S_BF_ISSUE;

                    when S_BF_ISSUE =>
                        if scale_c = '1' then
                            -- scaling pass: a' = N_INV * x  (a = 0, forward mode)
                            bf0_a_in <= (others => '0');  bf0_b_in <= ea0;
                            bf1_a_in <= (others => '0');  bf1_b_in <= ea1;
                            bf2_a_in <= (others => '0');  bf2_b_in <= ea2;
                            bf3_a_in <= (others => '0');  bf3_b_in <= ea3;
                            bf4_a_in <= (others => '0');  bf4_b_in <= oa0;
                            bf5_a_in <= (others => '0');  bf5_b_in <= oa1;
                            bf6_a_in <= (others => '0');  bf6_b_in <= oa2;
                            bf7_a_in <= (others => '0');  bf7_b_in <= oa3;
                            bf_inv   <= '0';
                        else
                            case mode_c is
                                when 0 =>      -- len >= 8
                                    bf0_a_in <= ea0;  bf0_b_in <= eb0;
                                    bf1_a_in <= ea1;  bf1_b_in <= eb1;
                                    bf2_a_in <= ea2;  bf2_b_in <= eb2;
                                    bf3_a_in <= ea3;  bf3_b_in <= eb3;
                                    bf4_a_in <= oa0;  bf4_b_in <= ob0;
                                    bf5_a_in <= oa1;  bf5_b_in <= ob1;
                                    bf6_a_in <= oa2;  bf6_b_in <= ob2;
                                    bf7_a_in <= oa3;  bf7_b_in <= ob3;
                                when 1 =>      -- len = 4
                                    bf0_a_in <= ea0;  bf0_b_in <= ea2;
                                    bf1_a_in <= ea1;  bf1_b_in <= ea3;
                                    bf2_a_in <= oa0;  bf2_b_in <= oa2;
                                    bf3_a_in <= oa1;  bf3_b_in <= oa3;
                                    bf4_a_in <= eb0;  bf4_b_in <= eb2;
                                    bf5_a_in <= eb1;  bf5_b_in <= eb3;
                                    bf6_a_in <= ob0;  bf6_b_in <= ob2;
                                    bf7_a_in <= ob1;  bf7_b_in <= ob3;
                                when others => -- len = 2
                                    bf0_a_in <= ea0;  bf0_b_in <= ea1;
                                    bf1_a_in <= oa0;  bf1_b_in <= oa1;
                                    bf2_a_in <= ea2;  bf2_b_in <= ea3;
                                    bf3_a_in <= oa2;  bf3_b_in <= oa3;
                                    bf4_a_in <= eb0;  bf4_b_in <= eb1;
                                    bf5_a_in <= ob0;  bf5_b_in <= ob1;
                                    bf6_a_in <= eb2;  bf6_b_in <= eb3;
                                    bf7_a_in <= ob2;  bf7_b_in <= ob3;
                            end case;
                            bf_inv <= inv_mode;
                        end if;
                        bf_valid_in <= '1';
                        state       <= S_BF_WAIT;

                    when S_BF_WAIT =>
                        if bf_valid_out = '1' then
                            int_addr_a <= to_unsigned(p_c, 5);
                            int_addr_b <= addr_b_calc;
                            if scale_c = '1' then
                                int_we_b <= '0';                 -- only a_out used
                            else
                                int_we_b <= '1';
                            end if;
                            -- route every butterfly output back to the cell it came from
                            case mode_c is
                                when 0 =>
                                    wea0 <= bf0_a_out;  web0 <= bf0_b_out;
                                    wea1 <= bf1_a_out;  web1 <= bf1_b_out;
                                    wea2 <= bf2_a_out;  web2 <= bf2_b_out;
                                    wea3 <= bf3_a_out;  web3 <= bf3_b_out;
                                    woa0 <= bf4_a_out;  wob0 <= bf4_b_out;
                                    woa1 <= bf5_a_out;  wob1 <= bf5_b_out;
                                    woa2 <= bf6_a_out;  wob2 <= bf6_b_out;
                                    woa3 <= bf7_a_out;  wob3 <= bf7_b_out;
                                when 1 =>
                                    wea0 <= bf0_a_out;  wea2 <= bf0_b_out;
                                    wea1 <= bf1_a_out;  wea3 <= bf1_b_out;
                                    woa0 <= bf2_a_out;  woa2 <= bf2_b_out;
                                    woa1 <= bf3_a_out;  woa3 <= bf3_b_out;
                                    web0 <= bf4_a_out;  web2 <= bf4_b_out;
                                    web1 <= bf5_a_out;  web3 <= bf5_b_out;
                                    wob0 <= bf6_a_out;  wob2 <= bf6_b_out;
                                    wob1 <= bf7_a_out;  wob3 <= bf7_b_out;
                                when others =>
                                    wea0 <= bf0_a_out;  wea1 <= bf0_b_out;
                                    woa0 <= bf1_a_out;  woa1 <= bf1_b_out;
                                    wea2 <= bf2_a_out;  wea3 <= bf2_b_out;
                                    woa2 <= bf3_a_out;  woa3 <= bf3_b_out;
                                    web0 <= bf4_a_out;  web1 <= bf4_b_out;
                                    wob0 <= bf5_a_out;  wob1 <= bf5_b_out;
                                    web2 <= bf6_a_out;  web3 <= bf6_b_out;
                                    wob2 <= bf7_a_out;  wob3 <= bf7_b_out;
                            end case;
                            int_we_a <= '1';
                            state    <= S_NEXT;
                        end if;

                    when S_NEXT =>
                        if scale_c = '1' then
                            -- scaling pass: rows 0..31
                            if p_c = 31 then
                                state <= S_DONE;
                            else
                                p_c   <= p_c + 1;
                                state <= S_SET_ADDR;
                            end if;

                        elsif mode_c = 0 then
                            -------------------------------------------------
                            -- len >= 8: p walks the group, groups walk the stage
                            -------------------------------------------------
                            if p_c = sp_c + h_c - 1 then
                                -- group finished
                                if sp_c + 2*h_c >= 32 then
                                    -- stage finished
                                    if inv_mode = '0' then
                                        k_c  <= k_c + 1;
                                        sp_c <= 0;
                                        p_c  <= 0;
                                        if h_c = 1 then
                                            mode_c <= 1;          -- next: len = 4
                                        else
                                            h_c <= h_c / 2;
                                        end if;
                                        state <= S_SET_ADDR;
                                    else
                                        if h_c = 16 then
                                            -- last GS stage done: 128^-1 scaling pass
                                            scale_c <= '1';
                                            p_c     <= 0;
                                        else
                                            h_c  <= h_c * 2;
                                            sp_c <= 0;
                                            p_c  <= 0;
                                            k_c  <= k_c - 1;
                                        end if;
                                        state <= S_SET_ADDR;
                                    end if;
                                else
                                    -- next group in the same stage
                                    sp_c <= sp_c + 2*h_c;
                                    p_c  <= sp_c + 2*h_c;
                                    if inv_mode = '0' then
                                        k_c <= k_c + 1;
                                    else
                                        k_c <= k_c - 1;
                                    end if;
                                    state <= S_SET_ADDR;
                                end if;
                            else
                                p_c   <= p_c + 1;
                                state <= S_SET_ADDR;
                            end if;

                        else
                            -------------------------------------------------
                            -- len = 4 (mode 1) / len = 2 (mode 2):
                            -- two rows per iteration, p steps by 2
                            -------------------------------------------------
                            if p_c = 30 then
                                -- stage finished
                                if inv_mode = '0' then
                                    if mode_c = 1 then
                                        mode_c <= 2;
                                        p_c    <= 0;
                                        k_c    <= k_c + 2;
                                        state  <= S_SET_ADDR;
                                    else
                                        state <= S_DONE;          -- len = 2 was last
                                    end if;
                                else
                                    if mode_c = 2 then
                                        mode_c <= 1;
                                        p_c    <= 0;
                                        k_c    <= k_c - 4;
                                    else
                                        mode_c <= 0;              -- next: len = 8
                                        h_c    <= 1;
                                        sp_c   <= 0;
                                        p_c    <= 0;
                                        k_c    <= k_c - 2;
                                    end if;
                                    state <= S_SET_ADDR;
                                end if;
                            else
                                p_c <= p_c + 2;
                                if inv_mode = '0' then
                                    if mode_c = 1 then
                                        k_c <= k_c + 2;
                                    else
                                        k_c <= k_c + 4;
                                    end if;
                                else
                                    if mode_c = 1 then
                                        k_c <= k_c - 2;
                                    else
                                        k_c <= k_c - 4;
                                    end if;
                                end if;
                                state <= S_SET_ADDR;
                            end if;
                        end if;

                    when S_DONE =>
                        busy    <= '0';
                        done    <= '1';
                        scale_c <= '0';
                        state   <= S_IDLE;

                end case;
            end if;
        end if;
    end process;

end architecture rtl;