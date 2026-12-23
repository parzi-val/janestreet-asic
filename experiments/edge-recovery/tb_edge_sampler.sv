`timescale 1ps/1ps
`default_nettype none

module tb_edge_sampler;
    localparam integer TICK = 16_666;
    localparam integer MAX_SYMBOLS = 256;
    reg clk = 0, rst_n = 0, enabled = 0;
    always #(TICK/2) clk = !clk;

    reg idle_positive = 1;
    reg [1:0] pins = 2'b01;
    reg [7:0] symbol_clocks = 40, delimiter_min = 40, delimiter_max = 120;
    wire [1:0] symbols [0:1];
    wire [1:0] valid, ended, errors;
    wire [7:0] delimiter_width [0:1];

    for (genvar receiver = 0; receiver < 2; receiver++) begin : receivers
        edge_sampler dut (
            .clk(clk), .rst_n(rst_n), .enabled(enabled), .align_transitions(receiver == 1),
            .pins(pins), .idle_positive(idle_positive), .symbol_clocks(symbol_clocks),
            .delimiter_min(delimiter_min), .delimiter_max(delimiter_max), .symbol(symbols[receiver]),
            .symbol_valid(valid[receiver]), .frame_end(ended[receiver]), .frame_error(errors[receiver]),
            .delimiter_clocks(delimiter_width[receiver])
        );
    end

    integer count [0:1], endings [0:1], faults [0:1];
    reg [1:0] observed [0:1][0:MAX_SYMBOLS-1];
    reg [1:0] expected [0:MAX_SYMBOLS-1];
    integer expected_count;
    reg [1:0] peer_symbol;
    bit watch = 0;
    integer shortest, longest;

    always @(negedge clk) if (watch) begin
        for (integer receiver = 0; receiver < 2; receiver++) begin
            if (valid[receiver]) begin
                if (count[receiver] >= MAX_SYMBOLS) $fatal(1, "Unexpected stream length");
                observed[receiver][count[receiver]] = symbols[receiver];
                count[receiver]++;
            end
            if (ended[receiver]) endings[receiver]++;
            if (errors[receiver]) faults[receiver]++;
        end
    end

    task automatic send_level(input integer symbol_ps);
        integer jitter;
        expected[expected_count] = peer_symbol;
        pins = peer_symbol;
        // Bounded deterministic period variation, independent of the launch phase.
        jitter = ((expected_count * 7) % 5 - 2) * 1_000;
        expected_count++;
        #(symbol_ps + jitter);
    endtask

    task automatic send_bit(input bit value, input integer symbol_ps);
        if (!value) peer_symbol = ~peer_symbol;
        send_level(symbol_ps);
    endtask

    task automatic send_symbols(input integer symbol_ps, input integer bytes, input integer pattern);
        reg [7:0] data;
        integer ones;
        // The USB-style SYNC is seven zero bits followed by one one bit.
        for (integer bit_index = 0; bit_index < 7; bit_index++) send_bit(0, symbol_ps);
        send_bit(1, symbol_ps);
        ones = 1;
        for (integer byte_index = 0; byte_index < bytes; byte_index++) begin
            data = (byte_index % 3 == 0 ? 8'hff : 8'h31 * byte_index) ^ pattern;
            for (integer bit_index = 0; bit_index < 8; bit_index++) begin
                send_bit(data[bit_index], symbol_ps);
                ones = data[bit_index] ? ones + 1 : 0;
                if (ones == 6) begin
                    send_bit(0, symbol_ps);
                    ones = 0;
                end
            end
        end
    endtask

    task automatic send_manchester(input integer symbol_ps, input integer bytes, input integer pattern);
        bit data;
        for (integer index = 0; index < bytes*8; index++) begin
            // Start with a transition from idle to arm the sampler.
            data = index != 0 && (index*19 + index/3 + pattern) % 11 < 6;
            peer_symbol = data ? {!idle_positive, idle_positive} : {idle_positive, !idle_positive};
            send_level(symbol_ps);
            peer_symbol = ~peer_symbol;
            send_level(symbol_ps);
        end
    endtask

    function automatic bit same_symbols(input integer receiver);
        same_symbols = count[receiver] == expected_count;
        for (integer index = 0; index < expected_count; index++)
            if (observed[receiver][index] !== expected[index]) same_symbols = 0;
    endfunction

    task automatic exercise(
        input integer phase, input integer symbol_ps, input integer delimiter_ps,
        input integer bytes, input integer pattern, input bit accepted, input bit illegal_pair, input bit manchester,
        output bit fixed_pass
    );
        // Re-arm after idle, under both idle polarities and variable launch phase.
        @(negedge clk);
        watch = 0;
        expected_count = 0;
        for (integer receiver = 0; receiver < 2; receiver++) begin
            count[receiver] = 0;
            endings[receiver] = 0;
            faults[receiver] = 0;
        end
        peer_symbol = {!idle_positive, idle_positive};
        pins = peer_symbol;
        repeat (8) @(posedge clk);
        #(100 + phase*TICK/16);
        watch = 1;
        if (manchester) send_manchester(symbol_ps, bytes, pattern);
        else send_symbols(symbol_ps, bytes, pattern);
        pins = illegal_pair ? 2'b11 : 2'b00;
        #(delimiter_ps);
        pins = {!idle_positive, idle_positive};
        repeat (8) @(posedge clk);
        #100;
        watch = 0;
        if (!same_symbols(1) || endings[1] != integer'(accepted) || faults[1] != integer'(!accepted))
            $fatal(1, "Aligned receiver failed: phase=%0d symbol_ps=%0d delimiter_ps=%0d symbols=%0d/%0d end=%0d fault=%0d",
                   phase, symbol_ps, delimiter_ps, count[1], expected_count, endings[1], faults[1]);
        if (!illegal_pair && accepted) begin
            if (delimiter_width[1] < shortest) shortest = delimiter_width[1];
            if (delimiter_width[1] > longest) longest = delimiter_width[1];
        end
        fixed_pass = same_symbols(0) && endings[0] == integer'(accepted) && faults[0] == integer'(!accepted);
    endtask

    task automatic sweep(
        input integer ppm, input integer clocks, input integer delimiter_ps, input integer bytes, input bit manchester
    );
        integer symbol_ps, fixed_total;
        bit fixed_pass;
        symbol_ps = integer'((64'sd1_000_000 * TICK * clocks) / (64'sd1_000_000 + ppm));
        shortest = 255;
        longest = 0;
        fixed_total = 0;
        for (integer phase = 0; phase < 16; phase++) begin
            exercise(phase, symbol_ps, delimiter_ps, bytes, phase % 3, 1, 0, manchester, fixed_pass);
            fixed_total += integer'(fixed_pass);
        end
        if (ppm >= -500 && ppm <= 500 && fixed_total != 16)
            $fatal(1, "Fixed-clock nominal control failed");
        $display("PASS aligned=16/16 fixed=%0d/16 clocks=%0d ppm=%0d delimiter_ps=%0d delimiter_ticks=%0d..%0d bytes=%0d manchester=%0d",
                 fixed_total, clocks, ppm, delimiter_ps, shortest, longest, bytes, manchester);
    endtask

    initial begin
        bit unused;
        repeat (6) @(negedge clk);
        rst_n = 1;
        enabled = 1;
        for (integer ppm = -500; ppm <= 500; ppm += 500) begin
            sweep(ppm, 40, 1_333_280, 3, 0);
            sweep(ppm, 40, 680_000, 3, 0);
        end
        sweep(-15_000, 40, 680_000, 20, 0);
        sweep(15_000, 40, 680_000, 20, 0);
        for (integer phase = 0; phase < 16; phase++) begin
            exercise(phase, 666_640, 200_000, 3, 0, 0, 0, 0, unused);
            exercise(phase, 666_640, 1_333_280, 3, 0, 0, 1, 0, unused);
        end
        exercise(7, 666_640, 680_000, 3, 0, 1, 0, 0, unused);
        $display("PASS aligned rejected 16 short delimiters and 16 illegal differential pairs, then re-armed");
        @(negedge clk);
        enabled = 0;
        idle_positive = 0;
        pins = 2'b10;
        symbol_clocks = 6;
        delimiter_min = 6;
        delimiter_max = 255;
        repeat (5) @(negedge clk);
        enabled = 1;
        sweep(-15_000, 6, 116_662, 20, 0);
        sweep(15_000, 6, 116_662, 20, 0);
        exercise(5, 99_996, 300*TICK, 2, 0, 0, 0, 0, unused);
        exercise(5, 99_996, 255*TICK, 2, 0, 1, 0, 0, unused);
        $display("PASS saturated delimiter counter rejected 300 clocks and accepted 255");
        @(negedge clk);
        enabled = 0;
        symbol_clocks = 3;
        delimiter_min = 3;
        delimiter_max = 12;
        repeat (5) @(negedge clk);
        enabled = 1;
        sweep(-15_000, 3, 116_662, 12, 1);
        sweep(15_000, 3, 116_662, 12, 1);
        $finish;
    end

    initial begin
        #(64'd600_000*TICK);
        $fatal(1, "Timed out");
    end
endmodule

`default_nettype wire
