`timescale 1ns/1ps
`default_nettype none

module tb_edge_rx_port;
    reg clk = 0, rst_n = 0, running = 0;
    always #5 clk = !clk;
    reg [7:0] gpio_in = 1, gpio_oe = 0;
    reg write_control = 0, write_timing = 0, take = 0;
    reg [31:0] host_wdata = 0;
    wire ready;
    wire [2:0] event_data;

    edge_rx_port dut (
        .clk(clk), .rst_n(rst_n), .running(running), .gpio_in(gpio_in), .gpio_oe(gpio_oe),
        .write_control(write_control), .write_timing(write_timing), .host_wdata(host_wdata),
        .control_data(), .timing_data(), .take(take), .ready(ready), .event_data(event_data)
    );

    task automatic symbol(input [1:0] levels);
        gpio_in[1:0] = levels;
        repeat (8) @(negedge clk);
    endtask

    task automatic end_frame;
        gpio_in[1:0] = 0;
        repeat (6) @(negedge clk);
        gpio_in[1:0] = 1;
        repeat (8) @(negedge clk);
    endtask

    task automatic expect_event(input [2:0] value);
        if (ready !== 1 || event_data !== value)
            $fatal(1, "Expected event %d, ready=%b value=%d", value, ready, event_data);
        take = 1;
        @(negedge clk);
        take = 0;
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1;
        write_timing = 1;
        host_wdata = 32'h000c0408;
        @(negedge clk);
        write_timing = 0;
        write_control = 1;
        host_wdata = 32'h00000107;
        @(negedge clk);
        write_control = 0;
        running = 1;
        repeat (8) @(negedge clk);

        for (integer i = 0; i < 7; i++) symbol(i % 2 == 0 ? 2 : 1);
        end_frame();
        expect_event(5);
        if (ready !== 0) $fatal(1, "Overflow left stale events queued");

        gpio_oe = 2;
        symbol(2);
        symbol(1);
        end_frame();
        if (ready !== 0) $fatal(1, "Receive port captured local transmit traffic");
        gpio_oe = 0;
        repeat (8) @(negedge clk);

        symbol(2);
        symbol(1);
        end_frame();
        expect_event(2);
        expect_event(1);
        expect_event(4);
        if (ready !== 0) $fatal(1, "Unexpected event after valid frame");
        $display("PASS receive FIFO reports overflow, skips local transmit, and rearms");
        $finish;
    end

    initial begin
        #5000;
        $fatal(1, "Receive FIFO test timed out");
    end
endmodule

`default_nettype wire
