`timescale 1ps/1ps
`default_nettype none

module tb_rules;
    localparam integer TICK = 16666, BITS = 128;
    reg clk = 0, rst_n = 0, measure = 0;
    always #(TICK/2) clk = !clk;
    reg [7:0] ui = 0, gpio = 0;
    wire [7:0] uo, out, oe;

    tt_um_js_protocol_emulator dut (
        .clk(clk), .rst_n(rst_n), .ena(1'b1), .ui_in(ui), .uo_out(uo),
        .uio_in(gpio), .uio_out(out), .uio_oe(oe)
    );

    task automatic beat(input bit first, input [3:0] data, output [3:0] reply);
        bit request;
        @(negedge clk);
        request = !ui[4];
        ui[5] = first;
        ui[3:0] = data;
        repeat (2) @(negedge clk);
        ui[4] = request;
        wait (uo[4] === request);
        #1;
        reply = uo[3:0];
    endtask

    task automatic write_reg(input [7:0] address, input [31:0] value);
        reg [3:0] ignored;
        beat(1, 1, ignored);
        beat(0, address[3:0], ignored);
        beat(0, address[7:4], ignored);
        for (integer i = 0; i < 8; i++) beat(0, value[4*i+:4], ignored);
    endtask

    task automatic expect_reg(input [7:0] address, input [31:0] expected);
        reg [3:0] ignored, nibble;
        reg [31:0] value;
        beat(1, 0, ignored);
        beat(0, address[3:0], ignored);
        beat(0, address[7:4], ignored);
        for (integer i = 0; i < 8; i++) begin
            beat(0, 0, nibble);
            value[4*i+:4] = nibble;
        end
        if (value !== expected)
            $fatal(1, "Register %h returned %h, expected %h", address, value, expected);
    endtask

    function automatic [31:0] rule(
        input [1:0] event_id, input [4:0] state, input [4:0] next_state, input [1:0] drive
    );
        rule = {1'b0, 9'h100, drive, next_state, 1'b1, 7'h7f, event_id, state};
    endfunction

    task automatic configure_rules;
        reg [31:0] masked_rule;
        write_reg(8'h02, 32'h08); // Lane 0, GPIO 0 to GPIO 1.
        write_reg(8'h12, 32'h0c); // Lane 1, GPIO 4 to GPIO 5.
        write_reg(8'h08, rule(1, 0, 1, 2));
        write_reg(8'h09, rule(2, 1, 0, 3));
        write_reg(8'h0a, rule(3, 0, 7, 3)); // A timeout would select the wrong state.
        masked_rule = rule(1, 0, 9, 3);
        masked_rule[13:7] = 7'h60;
        write_reg(8'h0f, masked_rule); // Lower priority than the exact rising-edge rule.
        write_reg(8'h20, 32'ha0); // Lane 1, rising edge in state 0.
        write_reg(8'h21, 32'h43); // State 3, drive low.
    endtask

    task automatic collision(input integer phase);
        write_reg(8'h10, 1);
        write_reg(8'h00, 1);
        // The host ACK is returned 1 ps after the edge that started the timer.
        fork
            begin
                #(8*TICK + phase - 1);
                gpio[4] = 1;
                #(TICK);
                gpio[0] = 1;
                #(TICK);
                gpio[0] = 0;
            end
            begin
                #(11*TICK);
                if (oe[1] !== 0 || oe[5] !== 0)
                    $fatal(1, "Pin action occurred before the synchronized event");
                #(TICK);
                if (oe[1] !== 1 || out[1] !== 0 || oe[5] !== 0)
                    $fatal(1, "Edge did not beat timeout while the SRAM read was in flight");
                #(TICK);
                if (oe[1] !== 1 || out[1] !== 1 || oe[5] !== 1 || out[5] !== 0)
                    $fatal(1, "Second edge did not use fresh state or the SRAM action was late");
            end
        join
        expect_reg(8'h01, 32'h05);
        expect_reg(8'h11, 32'h1d);
        expect_reg(8'h04, 2);
        expect_reg(8'h14, 1);
        write_reg(8'h00, 2);
        write_reg(8'h10, 2);
        if (oe !== 0) $fatal(1, "STOP did not release the pins");
        gpio = 0;
    endtask

    task automatic competing_misses;
        write_reg(8'h08, 0);
        write_reg(8'h0f, 0);
        write_reg(8'h03, 0);
        write_reg(8'h20, 32'h20);
        write_reg(8'h21, 32'h44); // Lane 0, rising edge: state 4 and drive low.
        write_reg(8'h10, 1);
        write_reg(8'h00, 1);
        @(negedge clk);
        gpio = 8'h11;
        @(negedge clk);
        gpio[0] = 0; // The second event in a context with a miss is counted as dropped.
        repeat (3) @(posedge clk);
        #1;
        if (oe !== 0) $fatal(1, "Cold result committed before a read completed");
        @(posedge clk);
        #1;
        if (oe !== 8'h02 || out[1] !== 0) $fatal(1, "First cold result was misrouted");
        @(posedge clk);
        #1;
        if (oe !== 8'h22 || out[5] !== 0) $fatal(1, "Second cold result was misrouted");
        expect_reg(8'h01, 32'h25);
        expect_reg(8'h11, 32'h1d);
        expect_reg(8'h04, 32'h00010001);
        expect_reg(8'h14, 1);
    endtask

    task automatic incumbent_program;
        string program_path;
        integer file_id, scanned;
        reg [15:0] word;
        if (!$value$plusargs("program=%s", program_path))
            $fatal(1, "Set +program for the incumbent");
        file_id = $fopen(program_path, "r");
        if (!file_id) $fatal(1, "Cannot open %s", program_path);
        write_reg(8'h20, 2);
        write_reg(8'h42, 0);
        scanned = $fscanf(file_id, "%h", word);
        while (scanned == 1) begin
            write_reg(8'h43, {16'b0, word});
            scanned = $fscanf(file_id, "%h", word);
        end
        if (!$feof(file_id)) $fatal(1, "Invalid program %s", program_path);
        $fclose(file_id);
        write_reg(8'h40, 1);
    endtask

    time output_time [0:2*BITS-1];
    reg output_level [0:2*BITS-1];
    integer output_count = 0;
    always @(oe[1] or out[1]) begin
        if (measure && oe[1]) begin
            if (output_count < 2*BITS) begin
                output_time[output_count] = $time;
                output_level[output_count] = out[1];
            end
            output_count++;
        end
    end

    function automatic integer symbol_high(input integer half, input integer bit_index);
        symbol_high = half + (((bit_index * 13 + bit_index / 3) % 7) < 3);
    endfunction

    task automatic stream(input integer half, input bit incumbent);
        integer high_clocks, good_bits;
        time first_input;
        if (incumbent)
            incumbent_program();
        else begin
            configure_rules();
            write_reg(8'h00, 1);
        end
        repeat (24) @(negedge clk);
        #1;
        measure = 1;
        first_input = $time;
        for (integer bit_index = 0; bit_index < BITS; bit_index++) begin
            high_clocks = symbol_high(half, bit_index);
            gpio[0] = 1;
            #(TICK * high_clocks);
            gpio[0] = 0;
            #(TICK * (2*half + 1 - high_clocks));
        end
        // Include the final delayed outputs in the matched trace window.
        #(10*TICK);
        measure = 0;
        good_bits = 0;
        if (output_count == 2*BITS) begin
            for (integer i = 0; i < BITS; i++) begin
                if (output_level[2*i] === 0 && output_level[2*i+1] === 1 &&
                    output_time[2*i+1] - output_time[2*i] == TICK*symbol_high(half, i) &&
                    output_time[2*i] - output_time[0] == TICK*i*(2*half+1))
                    good_bits++;
            end
        end
        $display("STREAM half=%0d bits=%0d expected=%0d edges=%0d first_latency_ps=%0d",
                 half, good_bits, BITS, output_count, output_count ? output_time[0] - first_input : 0);
    endtask

    integer half;
    string vcd_path;
    initial begin
        if ($value$plusargs("vcd=%s", vcd_path)) begin
            $dumpfile(vcd_path);
            $dumpvars(1, measure);
            $dumpvars(0, dut);
        end
        repeat (6) @(negedge clk);
        rst_n = 1;
        repeat (6) @(negedge clk);
        if ($value$plusargs("half=%d", half)) begin
            if (half < 1) $fatal(1, "A half interval must be at least one clock");
            stream(half, $test$plusargs("incumbent"));
        end else begin
            configure_rules();
            write_reg(8'h03, 12);
            for (integer phase = 0; phase < 16; phase++)
                collision(50 + TICK*phase/16);
            competing_misses();
            $display("PASS 16 phases, resident feedback, timeout priority, SRAM arbitration, busy drop");
        end
        $finish;
    end

    initial begin
        #(80_000*TICK);
        $fatal(1, "Test timed out");
    end
endmodule

`default_nettype wire
