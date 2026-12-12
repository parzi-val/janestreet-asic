`timescale 1ns/1ps
`default_nettype none

module tb_lanes;
    reg clk = 0;
    always #5 clk = !clk;

    reg rst_n = 0, host_wr = 0, host_rd = 0;
    reg [7:0] host_addr = 0;
    reg [31:0] host_wdata = 0;
    wire [31:0] host_rdata;
    reg [7:0] raw_pins = 0;
    reg [7:0] gpio_meta = 0, gpio_in = 0;
    wire [7:0] gpio_out, gpio_oe;
    reg [31:0] ticks = 0;

    always @(posedge clk) begin
        if (!rst_n) begin
            ticks <= 0;
            gpio_meta <= 0;
            gpio_in <= 0;
        end else begin
            ticks <= ticks + 1;
            gpio_meta <= raw_pins;
            gpio_in <= gpio_meta;
        end
    end

    candidate_core core (
        .clk(clk), .rst_n(rst_n), .host_wr(host_wr), .host_rd(host_rd),
        .host_addr(host_addr), .host_wdata(host_wdata), .host_rdata(host_rdata),
        .gpio_in(gpio_in), .gpio_out(gpio_out), .gpio_oe(gpio_oe)
    );

    task automatic write_host(input [7:0] address, input [31:0] data);
        @(negedge clk);
        host_addr = address;
        host_wdata = data;
        host_wr = 1;
        @(negedge clk);
        host_wr = 0;
    endtask

    task automatic read_host(input [7:0] address, output [31:0] data);
        @(negedge clk);
        host_addr = address;
        host_rd = 1;
        #1 data = host_rdata;
        @(negedge clk);
        host_rd = 0;
    endtask

    task automatic load_program(input [7:0] base, input string path);
        integer file_handle, result;
        reg [31:0] insn;
        file_handle = $fopen(path, "r");
        if (file_handle == 0) $fatal(1, "Could not open %s", path);
        write_host(base + 8'h02, 0);
        result = $fscanf(file_handle, "%h", insn);
        while (result == 1) begin
            write_host(base + 8'h03, insn);
            result = $fscanf(file_handle, "%h", insn);
        end
        if (!$feof(file_handle)) $fatal(1, "Invalid program file %s", path);
        $fclose(file_handle);
    endtask

    task automatic check_edge(input bit value, input integer phase, output [31:0] edge_tick);
        @(negedge clk);
        #(phase);
        raw_pins[6] = value;
        for (integer cycle = 0; cycle < 4; cycle++) begin
            @(posedge clk);
            if (cycle == 2) edge_tick = ticks;
            #1;
            if (gpio_oe !== 8'h30 || gpio_out[5] !== 0)
                $fatal(1, "Pin ownership changed during edge response");
            if (gpio_out[4] !== (cycle == 3 ? value : !value))
                $fatal(1, "Unexpected pin-4 response cycle %0d, requested value %b", cycle, value);
        end
    endtask

    string response_program, blocking_program;
    reg [31:0] data, edge_tick, fifo_data;
    initial begin
        if (!$value$plusargs("respond=%s", response_program)
            || !$value$plusargs("block=%s", blocking_program))
            $fatal(1, "Set +respond and +block");
        repeat (3) @(negedge clk);
        rst_n = 1;
        write_host(8'h20, 32'h3020);
        load_program(8'h00, response_program);
        load_program(8'h10, blocking_program);

        write_host(8'h10, 1);
        write_host(8'h00, 1);
        repeat (4) @(negedge clk);
        read_host(8'h18, data);
        if (data[19:14] !== 6'd1 || data[13:0] !== 0)
            $fatal(1, "Lane 1 is not blocked on an empty TX FIFO");
        if (gpio_oe !== 8'h30 || gpio_out !== 0)
            $fatal(1, "Unexpected pin state while both lanes attempt to drive pins 4 and 5");

        check_edge(1, 1, edge_tick);
        read_host(8'h07, data);
        if (data !== edge_tick) $fatal(1, "Incorrect rising-edge timestamp");
        write_host(8'h20, 0);
        read_host(8'h20, data);
        if (data !== 32'h3020) $fatal(1, "Ownership changed while lanes were running");

        check_edge(0, 3, edge_tick);
        read_host(8'h07, data);
        if (data !== edge_tick) $fatal(1, "Incorrect falling-edge timestamp");
        check_edge(1, 4, edge_tick);
        read_host(8'h07, data);
        if (data !== edge_tick) $fatal(1, "Incorrect later rising-edge timestamp");
        read_host(8'h18, data);
        if (data[19:14] !== 6'd1 || data[13:0] !== 0)
            $fatal(1, "An unrelated lane left its FIFO wait");

        check_edge(0, 1, edge_tick);
        fork
            begin
                write_host(8'h14, 8'hb5);
                repeat (10) @(negedge clk);
                read_host(8'h15, fifo_data);
                if (fifo_data !== 32'hb5) $fatal(1, "Lane 1 did not resume with the queued byte");
            end
            begin
                // JMP takes one cycle, then the 32-cycle WAIT branches to HALT.
                repeat (33) begin
                    @(posedge clk);
                    #1;
                    if (gpio_oe !== 8'h30) $fatal(1, "Lane 0 stopped before its deadline");
                end
                @(posedge clk);
                #1;
                if (gpio_oe !== 8'h20) $fatal(1, "Deadline did not release lane 0 on time");
            end
        join
        read_host(8'h08, data);
        if (data[7:0] !== 1 || data[19:14] !== 7 || gpio_oe !== 8'h20)
            $fatal(1, "Missing lane-0 timeout, branch, or pad release: %08x OE=%x", data, gpio_oe);
        read_host(8'h11, data);
        if (data[3:0] !== 4'b0011) $fatal(1, "Lane-0 timeout affected lane 1");

        write_host(8'h10, 2);
        if (gpio_oe !== 0) $fatal(1, "STOP did not release the remaining pad");
        $display("PASS edge isolation, timestamp, ownership, timeout, and FIFO resume");
        $display("METRIC pio_raw_sample_to_action=3 synchronized_recognition_to_action=1");
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "Lane test timed out");
    end
endmodule

`default_nettype wire
