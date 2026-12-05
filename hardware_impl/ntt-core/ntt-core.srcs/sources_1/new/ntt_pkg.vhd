-------------------------------------------------------------------------------
-- ntt_pkg.vhd
-- Package for ML-KEM (Kyber) 256-point negacyclic NTT accelerator.
-- Modulus q = 3329, n = 256, primitive 256th root of unity zeta = 17.
-- Zeta table below is zetas[i] = zeta^(bitrev7(i)) mod q, i = 0..127,
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package ntt_pkg is

    constant Q_MOD   : integer := 3329;
    constant N_PTS   : integer := 256;
    constant CW      : integer := 13;   -- coefficient width, covers 0..3328

    subtype coeff_t is std_logic_vector(CW-1 downto 0);

    type coeff_array_t is array (0 to N_PTS-1) of coeff_t;

    -- one RAM row = 4 coefficient cells
    type row_t is array (0 to 3) of coeff_t;
    type zeta_array_t  is array (0 to 127) of coeff_t;

    -- Barrett reduction constant for q = 3329: m = floor(2**26 / q) = 20158
    constant BARRETT_K : integer := 26;
    constant BARRETT_M : integer := 20158;
    
        -- 128^-1 mod q, final scaling factor of the inverse NTT
    constant N_INV     : integer := 3303;

    constant ZETAS : zeta_array_t := (
    0 => std_logic_vector(to_unsigned(1, 13)),
    1 => std_logic_vector(to_unsigned(1729, 13)),
    2 => std_logic_vector(to_unsigned(2580, 13)),
    3 => std_logic_vector(to_unsigned(3289, 13)),
    4 => std_logic_vector(to_unsigned(2642, 13)),
    5 => std_logic_vector(to_unsigned(630, 13)),
    6 => std_logic_vector(to_unsigned(1897, 13)),
    7 => std_logic_vector(to_unsigned(848, 13)),
    8 => std_logic_vector(to_unsigned(1062, 13)),
    9 => std_logic_vector(to_unsigned(1919, 13)),
    10 => std_logic_vector(to_unsigned(193, 13)),
    11 => std_logic_vector(to_unsigned(797, 13)),
    12 => std_logic_vector(to_unsigned(2786, 13)),
    13 => std_logic_vector(to_unsigned(3260, 13)),
    14 => std_logic_vector(to_unsigned(569, 13)),
    15 => std_logic_vector(to_unsigned(1746, 13)),
    16 => std_logic_vector(to_unsigned(296, 13)),
    17 => std_logic_vector(to_unsigned(2447, 13)),
    18 => std_logic_vector(to_unsigned(1339, 13)),
    19 => std_logic_vector(to_unsigned(1476, 13)),
    20 => std_logic_vector(to_unsigned(3046, 13)),
    21 => std_logic_vector(to_unsigned(56, 13)),
    22 => std_logic_vector(to_unsigned(2240, 13)),
    23 => std_logic_vector(to_unsigned(1333, 13)),
    24 => std_logic_vector(to_unsigned(1426, 13)),
    25 => std_logic_vector(to_unsigned(2094, 13)),
    26 => std_logic_vector(to_unsigned(535, 13)),
    27 => std_logic_vector(to_unsigned(2882, 13)),
    28 => std_logic_vector(to_unsigned(2393, 13)),
    29 => std_logic_vector(to_unsigned(2879, 13)),
    30 => std_logic_vector(to_unsigned(1974, 13)),
    31 => std_logic_vector(to_unsigned(821, 13)),
    32 => std_logic_vector(to_unsigned(289, 13)),
    33 => std_logic_vector(to_unsigned(331, 13)),
    34 => std_logic_vector(to_unsigned(3253, 13)),
    35 => std_logic_vector(to_unsigned(1756, 13)),
    36 => std_logic_vector(to_unsigned(1197, 13)),
    37 => std_logic_vector(to_unsigned(2304, 13)),
    38 => std_logic_vector(to_unsigned(2277, 13)),
    39 => std_logic_vector(to_unsigned(2055, 13)),
    40 => std_logic_vector(to_unsigned(650, 13)),
    41 => std_logic_vector(to_unsigned(1977, 13)),
    42 => std_logic_vector(to_unsigned(2513, 13)),
    43 => std_logic_vector(to_unsigned(632, 13)),
    44 => std_logic_vector(to_unsigned(2865, 13)),
    45 => std_logic_vector(to_unsigned(33, 13)),
    46 => std_logic_vector(to_unsigned(1320, 13)),
    47 => std_logic_vector(to_unsigned(1915, 13)),
    48 => std_logic_vector(to_unsigned(2319, 13)),
    49 => std_logic_vector(to_unsigned(1435, 13)),
    50 => std_logic_vector(to_unsigned(807, 13)),
    51 => std_logic_vector(to_unsigned(452, 13)),
    52 => std_logic_vector(to_unsigned(1438, 13)),
    53 => std_logic_vector(to_unsigned(2868, 13)),
    54 => std_logic_vector(to_unsigned(1534, 13)),
    55 => std_logic_vector(to_unsigned(2402, 13)),
    56 => std_logic_vector(to_unsigned(2647, 13)),
    57 => std_logic_vector(to_unsigned(2617, 13)),
    58 => std_logic_vector(to_unsigned(1481, 13)),
    59 => std_logic_vector(to_unsigned(648, 13)),
    60 => std_logic_vector(to_unsigned(2474, 13)),
    61 => std_logic_vector(to_unsigned(3110, 13)),
    62 => std_logic_vector(to_unsigned(1227, 13)),
    63 => std_logic_vector(to_unsigned(910, 13)),
    64 => std_logic_vector(to_unsigned(17, 13)),
    65 => std_logic_vector(to_unsigned(2761, 13)),
    66 => std_logic_vector(to_unsigned(583, 13)),
    67 => std_logic_vector(to_unsigned(2649, 13)),
    68 => std_logic_vector(to_unsigned(1637, 13)),
    69 => std_logic_vector(to_unsigned(723, 13)),
    70 => std_logic_vector(to_unsigned(2288, 13)),
    71 => std_logic_vector(to_unsigned(1100, 13)),
    72 => std_logic_vector(to_unsigned(1409, 13)),
    73 => std_logic_vector(to_unsigned(2662, 13)),
    74 => std_logic_vector(to_unsigned(3281, 13)),
    75 => std_logic_vector(to_unsigned(233, 13)),
    76 => std_logic_vector(to_unsigned(756, 13)),
    77 => std_logic_vector(to_unsigned(2156, 13)),
    78 => std_logic_vector(to_unsigned(3015, 13)),
    79 => std_logic_vector(to_unsigned(3050, 13)),
    80 => std_logic_vector(to_unsigned(1703, 13)),
    81 => std_logic_vector(to_unsigned(1651, 13)),
    82 => std_logic_vector(to_unsigned(2789, 13)),
    83 => std_logic_vector(to_unsigned(1789, 13)),
    84 => std_logic_vector(to_unsigned(1847, 13)),
    85 => std_logic_vector(to_unsigned(952, 13)),
    86 => std_logic_vector(to_unsigned(1461, 13)),
    87 => std_logic_vector(to_unsigned(2687, 13)),
    88 => std_logic_vector(to_unsigned(939, 13)),
    89 => std_logic_vector(to_unsigned(2308, 13)),
    90 => std_logic_vector(to_unsigned(2437, 13)),
    91 => std_logic_vector(to_unsigned(2388, 13)),
    92 => std_logic_vector(to_unsigned(733, 13)),
    93 => std_logic_vector(to_unsigned(2337, 13)),
    94 => std_logic_vector(to_unsigned(268, 13)),
    95 => std_logic_vector(to_unsigned(641, 13)),
    96 => std_logic_vector(to_unsigned(1584, 13)),
    97 => std_logic_vector(to_unsigned(2298, 13)),
    98 => std_logic_vector(to_unsigned(2037, 13)),
    99 => std_logic_vector(to_unsigned(3220, 13)),
    100 => std_logic_vector(to_unsigned(375, 13)),
    101 => std_logic_vector(to_unsigned(2549, 13)),
    102 => std_logic_vector(to_unsigned(2090, 13)),
    103 => std_logic_vector(to_unsigned(1645, 13)),
    104 => std_logic_vector(to_unsigned(1063, 13)),
    105 => std_logic_vector(to_unsigned(319, 13)),
    106 => std_logic_vector(to_unsigned(2773, 13)),
    107 => std_logic_vector(to_unsigned(757, 13)),
    108 => std_logic_vector(to_unsigned(2099, 13)),
    109 => std_logic_vector(to_unsigned(561, 13)),
    110 => std_logic_vector(to_unsigned(2466, 13)),
    111 => std_logic_vector(to_unsigned(2594, 13)),
    112 => std_logic_vector(to_unsigned(2804, 13)),
    113 => std_logic_vector(to_unsigned(1092, 13)),
    114 => std_logic_vector(to_unsigned(403, 13)),
    115 => std_logic_vector(to_unsigned(1026, 13)),
    116 => std_logic_vector(to_unsigned(1143, 13)),
    117 => std_logic_vector(to_unsigned(2150, 13)),
    118 => std_logic_vector(to_unsigned(2775, 13)),
    119 => std_logic_vector(to_unsigned(886, 13)),
    120 => std_logic_vector(to_unsigned(1722, 13)),
    121 => std_logic_vector(to_unsigned(1212, 13)),
    122 => std_logic_vector(to_unsigned(1874, 13)),
    123 => std_logic_vector(to_unsigned(1029, 13)),
    124 => std_logic_vector(to_unsigned(2110, 13)),
    125 => std_logic_vector(to_unsigned(2935, 13)),
    126 => std_logic_vector(to_unsigned(885, 13)),
    127 => std_logic_vector(to_unsigned(2154, 13))
    );

    function to_coeff(v : integer) return coeff_t;

end package ntt_pkg;

package body ntt_pkg is

    function to_coeff(v : integer) return coeff_t is
    begin
        return std_logic_vector(to_unsigned(v, CW));
    end function;

end package body ntt_pkg;