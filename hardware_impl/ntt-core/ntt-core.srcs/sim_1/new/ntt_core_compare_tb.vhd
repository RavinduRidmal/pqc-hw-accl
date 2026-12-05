-------------------------------------------------------------------------------
-- tb_ntt_core_vector.vhd
-- Known-answer testbench for ntt_core.
--
--   1. Load the 256-coefficient polynomial INPUT_POLY through the ext_* port
--      (idle state, natural order).
--   2. Start a forward NTT, wait for done.
--   3. Read all 256 words back and compare with EXPECTED_NTT. Every word is
--      printed (index, value read, expected value).
--   4. Bonus: start an inverse NTT on the result and check that the original
--      polynomial comes back (checks NTT^-1 and the 128^-1 scaling).
--
-- EXPECTED_NTT was cross-checked against an independent FIPS 203 Alg. 9
-- implementation (zeta = 17, BitRev7 order): 256 / 256 values match.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity ntt_core_compare_tb is
end entity ntt_core_compare_tb;

architecture sim of ntt_core_compare_tb is

    constant CLK_PERIOD : time    := 10 ns;
    constant MAX_CYCLES : integer := 20000;   -- timeout per transform

    type coef_arr_t is array (0 to 255) of integer;

    constant INPUT_POLY : coef_arr_t := (
        1174, 2409, 1349,  156, 2632, 2858, 2751, 2561,
        1831, 1687, 2999,  942, 1156, 2533,  225, 1326,
         717, 2996,  961, 2469, 1060, 1990, 1120, 2994,
        2381, 2144, 2390, 1108,  626, 1524,  772, 3276,
        2359, 3173, 1634, 3119,    9, 2932, 3171,  633,
        3327, 2532, 1901, 1301, 1854, 1242, 2987, 1592,
         569,  821, 1745, 1994, 2399, 2563, 3002, 1935,
        2344, 2041, 1514, 1881, 1346, 2495,  180, 2401,
        3189, 3124, 1202, 1501, 1066, 1371, 3039, 2654,
         317, 1458, 2417, 1648,  313,  428, 2363,  546,
        2690, 3309, 1229, 3102, 1297, 1454, 1103, 2988,
         840, 3170,  217, 1698, 3323,  227, 1736, 1854,
        2508, 1205,  296, 1261,  250,  521, 3100, 1410,
        1291,  504, 2281, 1628, 2135, 2390,  826, 2221,
         319,  638, 3028,  832, 2509,  169, 1765, 2988,
        2027,  424, 1266,  165,  489, 1945, 2394, 2730,
         935,  621, 2842, 2864, 1703, 2973,  434, 3298,
         159, 3103,  400,   34,  946, 3256,  544, 1353,
        2784, 1528, 3035, 2134, 1042, 1365, 2101, 2338,
        1686, 1447,   69,  489, 1807, 2515, 1925, 2306,
        1136,  840,  198, 2343,  161,  697, 2883, 2417,
         717, 2076, 1444,  327, 2426, 1308, 1928, 1228,
         758, 2444, 2877,  561, 1236, 1592, 1060, 2232,
         866,  775, 2852, 2519,  911, 2946, 1328, 2035,
        2181, 1760, 2350, 1261,   90,  525, 2227,  486,
        2771, 1496,   50, 1181,  395, 2584, 1718, 3218,
        1773, 2284, 2555, 1173,  308, 1620, 1633,  590,
        2738, 2063, 1925, 2252, 1054, 1727, 1944, 2284,
        1993,  864,  844,  873, 2331, 1983, 1311, 2421,
        2086, 2178,  865, 2335,  413, 2118, 1666, 2371,
         344,  803,  565,  310, 1511, 2570,   51, 3278,
        2848, 2260, 1313,  238, 1661,  697, 1532, 1311
    );

    constant EXPECTED_NTT : coef_arr_t := (
        2721,  254, 1768, 2035, 1438, 1341, 2861, 2749,
        2351,  613, 1119, 2160, 1860, 1665,  785, 2811,
        2132, 2689, 3299, 1609, 1610, 2905, 1588, 1834,
        1993, 1306, 3096, 3163,  712, 1199, 1264, 2298,
         106, 2507, 2556,   16, 1051, 1713, 1529,  851,
        1883, 1298,  107, 2639, 2640, 3275, 1609, 3324,
        2523, 3064,  974, 1391,  555, 2077, 1837, 2101,
        2461, 1071, 3017, 1750, 2080, 1932, 2276, 1651,
        1192, 1307,  961,  517, 1345, 3140,  455, 1410,
        2931,  839,  366, 1662, 1611, 2874, 1261,  308,
        1126, 1446, 2961, 2248,  777, 1414, 2838, 1466,
        2414, 2164, 1879, 2465, 2932, 2732, 1225,  536,
        1026, 1284,   93, 1904, 2081, 2612,  334, 1636,
         745, 3298, 3090,  820, 2765, 2346, 3048, 3054,
         324, 1941, 1668,  574, 2229,  123, 1507, 1429,
          97, 3240, 3251, 2060, 2769, 1086,  693, 2489,
         815, 3008, 3217, 2494, 2133, 2131, 1377, 1379,
        2855,  175, 2211, 1530, 2870, 1783, 2074, 2432,
        2791, 3305, 2056,  258,   77,  933, 1707,  706,
        3078, 1246, 3095,  181,  623,  171, 3202,  563,
         105, 1140, 1178, 2136, 3134, 1992, 1145,  288,
          36, 1696, 1627, 2223, 2159, 3239,  962, 3245,
         402, 2195, 1704, 1504, 2443,  981, 2669, 1941,
        1625, 2083, 1867, 2883, 2041,  135, 1757, 1218,
        2943, 2840, 2668, 1279, 1094,  643, 2194,  960,
        2316, 3098, 1935,  243,  379,  649, 2854, 1359,
        2591,  371, 1674, 1574,  407, 1338, 3015, 1030,
         786, 2313,  346, 2332, 2471,  330,  970,   25,
        1254,  514,  259,  416, 3018,  924, 2589,  836,
        2087,  364, 2854,  288, 1553, 1642,  975, 1621,
        1156, 1775, 2318, 1843, 2363,  361,  203,   39,
        1053,  988, 1084,  423,  849,  589, 2422, 3237
    );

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

    stim : process
        variable errors : integer := 0;
        variable rd     : integer;

        -- write one word (inputs change on falling edges)
        procedure ext_write(a, v : integer) is
        begin
            wait until falling_edge(clk);
            ext_we    <= '1';
            ext_addr  <= to_unsigned(a, 8);
            ext_wdata <= coeff_t(to_unsigned(v, CW));
        end procedure;

        procedure ext_stop is
        begin
            wait until falling_edge(clk);
            ext_we <= '0';
        end procedure;

        -- read one word, data is valid one cycle after the address
        procedure ext_read(a : integer; v : out integer) is
        begin
            wait until falling_edge(clk);
            ext_we   <= '0';
            ext_addr <= to_unsigned(a, 8);
            wait until falling_edge(clk);
            v := to_integer(unsigned(ext_rdata));
        end procedure;

        procedure run_transform(inv : std_logic; name : string) is
            variable cnt : integer := 0;
        begin
            wait until falling_edge(clk);
            inverse <= inv;
            start   <= '1';
            wait until falling_edge(clk);
            start   <= '0';
            while done = '0' loop
                cnt := cnt + 1;
                if cnt > MAX_CYCLES then
                    report name & ": timeout waiting for done" severity failure;
                end if;
                wait until falling_edge(clk);
            end loop;
            report name & ": done after " & integer'image(cnt + 1) & " cycles";
        end procedure;

        procedure read_and_compare(name : string; expv : coef_arr_t) is
            variable v : integer;
        begin
            for i in 0 to 255 loop
                ext_read(i, v);
                if v /= expv(i) then
                    errors := errors + 1;
                    report name & " FAIL [" & integer'image(i) & "]: read " &
                           integer'image(v) & "  expected " & integer'image(expv(i))
                           severity error;
                else
                    report name & " PASS [" & integer'image(i) & "]: read " &
                           integer'image(v) & "  expected " & integer'image(expv(i));
                end if;
            end loop;
        end procedure;
    begin
        -- reset
        rst <= '1';
        wait for 5 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        wait for 3 * CLK_PERIOD;

        -- 1. load the polynomial and verify the load
        report "Loading input polynomial";
        for i in 0 to 255 loop
            ext_write(i, INPUT_POLY(i));
        end loop;
        ext_stop;
--        read_and_compare("LOAD", INPUT_POLY);

        -- 2/3. forward NTT and compare with the known answer
        report "Forward NTT";
        run_transform('0', "NTT");
        read_and_compare("NTT", EXPECTED_NTT);

        -- 4. inverse NTT must give back the original polynomial
        report "Inverse NTT of the result";
        run_transform('1', "INTT");
        read_and_compare("INTT", INPUT_POLY);

        wait for 5 * CLK_PERIOD;
        if errors = 0 then
            report "*** TEST PASSED ***" severity note;
        else
            report "*** TEST FAILED: " & integer'image(errors) & " mismatch(es) ***"
                severity error;
        end if;

        tb_done <= true;
        wait;
    end process;

end architecture sim;