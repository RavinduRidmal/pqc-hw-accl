library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ntt_pkg.all;

entity barrett_reduce_tb is
end entity barrett_reduce_tb;

architecture sim of barrett_reduce_tb is

    constant CLK_PERIOD : time    := 10 ns;
    constant LAT        : integer := 3;
    constant XMAX       : integer := (Q_MOD-1) * (Q_MOD-1);

    signal clk       : std_logic := '0';
    signal rst       : std_logic := '1';
    signal valid_in  : std_logic := '0';
    signal x_in      : unsigned(25 downto 0) := (others => '0');
    signal valid_out : std_logic;
    signal r_out     : coeff_t;
    
    -- reference model pipeline
    type int_arr_t is array (0 to LAT-1) of integer;
    signal m_valid : std_logic_vector(0 to LAT-1) := (others => '0');
    signal m_r_out     : int_arr_t := (others => 0);
    
    signal done      : boolean := false;
    signal n_err     : integer := 0;
    signal n_chk     : integer := 0;
begin

    clk <= not clk after CLK_PERIOD/2 when not done;

    dut : entity work.barrett_reduce
        port map (
            clk       => clk,
            rst       => rst,
            valid_in  => valid_in,
            x_in      => x_in,
            valid_out => valid_out,
            r_out     => r_out
        );
        
        -- Reference model: shift valid and compute (x mod Q_MOD) directly
    ref_model : process(clk)
        variable v_err : integer := 0;
        variable v_chk : integer := 0;
        variable got   : integer;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                m_valid <= (others => '0');
            else
                if valid_out /= m_valid(LAT-1) then
                    report "valid_out mismatch: got " & std_logic'image(valid_out) &
                           " expected " & std_logic'image(m_valid(LAT-1))
                           severity error;
                    v_err := v_err + 1;
                elsif m_valid(LAT-1) = '1' then
                    report "#" & integer'image(v_chk) & " :" &
                               "  r_out=" & integer'image(to_integer(unsigned(r_out))) &
                               " (exp " & integer'image(m_r_out(LAT-1)) & ")" 
                               severity note;
                    v_chk := v_chk + 1;
                    got := to_integer(unsigned(r_out));
                    if got /= m_r_out(LAT-1) then
                        report "DATA mismatch: r_out=" & integer'image(got) &
                               " expected " & integer'image(m_r_out(LAT-1))
                               severity error;
                        v_err := v_err + 1;
                    end if;
                end if;
                
                m_valid <= valid_in & m_valid(0 to LAT-2);
                m_r_out <= (to_integer(x_in) mod Q_MOD) & m_r_out(0 to LAT-2);
            end if;
            n_err <= v_err;
            n_chk <= v_chk;
        end if;
    end process;

    stim : process        
    begin
        -- reset
        rst <= '1';
        wait for 5 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        
        valid_in <= '1';
        x_in <= to_unsigned(3329, 26);
        wait until falling_edge(clk);
        
        x_in <= TO_UNSIGNED(3330, 26);
        wait until falling_edge(clk);
        
        x_in <= TO_UNSIGNED(3328, 26);
        wait until falling_edge(clk);
        
        x_in <= TO_UNSIGNED(2 * 3329, 26);
        wait until falling_edge(clk);
        
        x_in <= TO_UNSIGNED(XMAX, 26);
        wait until falling_edge(clk);
        
        x_in <= TO_UNSIGNED(2580 * 3000, 26);
        wait until falling_edge(clk);
        
        valid_in <= '0';
        x_in <= to_unsigned(3329, 26);
        wait until falling_edge(clk);
        
        for i in 1 to LAT + 2 loop
            wait until falling_edge(clk);
        end loop;
        
        ---------------- summary ----------------
        wait for 2 * CLK_PERIOD;
        report "Transactions checked: " & integer'image(n_chk) &
               "   errors: " & integer'image(n_err);
        -- Test 6 flushes ~10 in-flight items on reset, so n_chk <= issued.
        if n_err = 0 and n_chk > 0 then
            report "*** TEST PASSED ***" severity note;
        else
            report "*** TEST FAILED ***" severity error;
        end if;
        
        done <= true;
        wait;

    end process;

end architecture sim;