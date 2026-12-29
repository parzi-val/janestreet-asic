`timescale 1ps/1ps

module tb_ethernet;
    localparam HALF_CLOCK = 8333;
    localparam HALF_SYMBOL = 6 * HALF_CLOCK;
    reg clk = 0;
    always #HALF_CLOCK clk = !clk;

    reg rst = 1;
    reg [7:0] tx_data = 0;
    reg tx_valid = 0;
    reg tx_last = 0;
    wire tx_ready, tx_error, tx_p, tx_n;
    ethernet_tx tx (.*);

    reg loopback = 1;
    reg stimulus_p = 0;
    reg stimulus_n = 0;
    wire rx_p = loopback ? tx_p : stimulus_p;
    wire rx_n = loopback ? tx_n : stimulus_n;
    wire [7:0] rx_data;
    wire rx_valid, rx_good, rx_error;
`ifdef DUAL_RECEIVER
    `include "tb_usb_switch.svh"
`else
    ethernet_rx rx (.*);
`endif

    reg [7:0] short_vector [0:71];
    reg [7:0] long_vector [0:1525];
    reg [7:0] received [0:1513];
    integer received_count = 0;
    integer good_count = 0;
    integer error_count = 0;
    integer tx_error_count = 0;

    always @(negedge clk) begin
        if (rx_valid) begin
            if (received_count == 1514) $fatal(1, "RX produced too many bytes");
            received[received_count] = rx_data;
            received_count = received_count + 1;
        end
        if (rx_good) good_count = good_count + 1;
        if (rx_error) error_count = error_count + 1;
        if (tx_error) tx_error_count = tx_error_count + 1;
    end

    function automatic [7:0] frame_byte(input integer index, input bit long_frame);
        frame_byte = long_frame ? long_vector[index] : short_vector[index];
    endfunction

    task automatic send_tx_bytes(input integer count, input bit long_frame);
        integer index;
        begin
            @(negedge clk);
            tx_valid = 1;
            for (index = 0; index < count; index = index + 1) begin
                tx_data = frame_byte(index + 8, long_frame);
                tx_last = index == count - 1;
                do @(posedge clk); while (!tx_ready);
                @(negedge clk);
            end
            tx_valid = 0;
            tx_last = 0;
        end
    endtask

    task automatic check_tx(input integer count, input bit long_frame);
        integer index, data_bit, half_cycle;
        reg [7:0] octet;
        bit symbol;
        begin
            wait ({tx_p, tx_n} == 2'b01);
            for (index = 0; index < count; index = index + 1) begin
                octet = frame_byte(index, long_frame);
                for (data_bit = 0; data_bit < 8; data_bit = data_bit + 1) begin
                    for (half_cycle = 0; half_cycle < 6; half_cycle = half_cycle + 1) begin
                        @(negedge clk);
                        symbol = half_cycle < 3 ? !octet[data_bit] : octet[data_bit];
                        if ({tx_p, tx_n} !== {symbol, !symbol})
                            $fatal(1, "TX byte %0d bit %0d clock %0d", index, data_bit, half_cycle);
                    end
                end
            end
            repeat (18) begin
                @(negedge clk);
                if ({tx_p, tx_n} !== 2'b10) $fatal(1, "TX positive tail");
            end
            repeat (576) begin
                @(negedge clk);
                if ({tx_p, tx_n} !== 2'b00) $fatal(1, "TX gap");
            end
            if (!tx_ready) $fatal(1, "TX did not rearm");
        end
    endtask

    task automatic drive_rx(
        input integer phase_offset,
        input integer half_period,
        input integer count,
        input bit long_frame,
        input integer corrupt_index,
        input integer tail_period
    );
        integer index, data_bit, jitter;
        reg [7:0] octet;
        bit symbol;
        begin
            @(negedge clk);
            #(phase_offset);
            for (index = 0; index < count; index = index + 1) begin
                octet = frame_byte(index, long_frame);
                if (index == corrupt_index) octet = octet ^ 8'h01;
                for (data_bit = 0; data_bit < 8; data_bit = data_bit + 1) begin
                    symbol = octet[data_bit];
                    jitter = (index * 7 + data_bit * 3) % 3001 - 1500;
                    {stimulus_p, stimulus_n} = {!symbol, symbol};
                    #(half_period + jitter);
                    {stimulus_p, stimulus_n} = {symbol, !symbol};
                    #(half_period - jitter);
                end
            end
            if (tail_period > 0) begin
                {stimulus_p, stimulus_n} = 2'b10;
                #(tail_period);
            end
            {stimulus_p, stimulus_n} = 2'b00;
            repeat (32) @(posedge clk);
            #1;
        end
    endtask

    task automatic check_rx(input integer body_count, input bit long_frame);
        integer index;
        begin
            if (received_count != body_count || good_count != 1 || error_count != 0)
                $fatal(1, "RX good frame end: bytes=%0d good=%0d error=%0d",
                       received_count, good_count, error_count);
            for (index = 0; index < body_count; index = index + 1) begin
                if (received[index] !== frame_byte(index + 8, long_frame))
                    $fatal(1, "RX byte %0d mismatch", index);
            end
        end
    endtask

    task automatic clear_rx_counts;
        begin
            received_count = 0;
            good_count = 0;
            error_count = 0;
        end
    endtask

    task automatic check_reject;
        begin
            if (good_count != 0 || error_count != 1)
                $fatal(1, "RX bad frame end: good=%0d error=%0d", good_count, error_count);
            clear_rx_counts();
        end
    endtask

    integer phase, offset;
    initial begin
        $readmemh("short.hex", short_vector);
        $readmemh("long.hex", long_vector);
        repeat (4) @(negedge clk);
        rst = 0;
`ifdef DUAL_RECEIVER
        check_usb(11'h000, 16'h1000);
        @(negedge clk);
        ethernet_mode = 1;
        repeat (4) @(negedge clk);
        if (usb_oe !== 2'b00 || usb_running) $fatal(1, "USB active in Ethernet mode");
`endif

        fork
            send_tx_bytes(34, 0);
            check_tx(72, 0);
        join
        check_rx(60, 0);
        clear_rx_counts();
        fork
            send_tx_bytes(1514, 1);
            check_tx(1526, 1);
        join
        check_rx(1514, 1);
        clear_rx_counts();
        loopback = 0;
        if (tx_error_count != 0) $fatal(1, "unexpected TX underrun");
        // Deliberately abandon a streaming frame after its first byte.
        @(negedge clk);
        tx_data = short_vector[8];
        tx_valid = 1;
        @(negedge clk);
        tx_valid = 0;
        wait (tx_error_count == 1);
        wait (tx_ready);
        fork
            send_tx_bytes(34, 0);
            check_tx(72, 0);
        join
        if (tx_error_count != 1) $fatal(1, "TX did not recover from underrun");

        // Sweep asynchronous phase and ±1.5% relative rate with symbol jitter.
        for (offset = -750; offset <= 750; offset = offset + 750) begin
            for (phase = 1; phase < 16000; phase = phase + 1000) begin
                drive_rx(phase, HALF_SYMBOL + offset, 72, 0, -1, 300000);
                check_rx(60, 0);
                clear_rx_counts();
            end
        end
        drive_rx(3071, HALF_SYMBOL + 750, 1526, 1, -1, 300000);
        check_rx(1514, 1);
        clear_rx_counts();
        drive_rx(713, HALF_SYMBOL, 72, 0, 7, 300000);  // Bad SFD
        check_reject();
        drive_rx(713, HALF_SYMBOL, 72, 0, 21, 300000); // Bad data/FCS
        check_reject();
        drive_rx(713, HALF_SYMBOL, 71, 0, -1, 300000); // Truncated FCS
        check_reject();
        drive_rx(713, HALF_SYMBOL, 72, 0, -1, 0);      // Missing tail
        check_reject();

        // A positive link pulse leaves the frame parser idle.
        {stimulus_p, stimulus_n} = 2'b10;
        #100000;
        {stimulus_p, stimulus_n} = 2'b00;
        repeat (32) @(posedge clk);
        if (good_count != 0 || error_count != 0) $fatal(1, "link pulse parsed as frame");
        drive_rx(713, HALF_SYMBOL, 72, 0, -1, 300000);
        check_rx(60, 0);

`ifdef DUAL_RECEIVER
        @(negedge clk);
        ethernet_mode = 0;
        repeat (4) @(negedge clk);
        check_usb(11'h7ff, 16'h47ff);
        @(negedge clk);
        ethernet_mode = 1;
        repeat (4) @(negedge clk);
        clear_rx_counts();
        drive_rx(713, HALF_SYMBOL, 72, 0, -1, 300000);
        check_rx(60, 0);
        $display("PASS USB bad CRC, NAK (including stuffed token) and mode changes in both directions");
`endif

        $display("PASS TX padded and maximum frames, timing, gap, loopback and underrun recovery");
        $display("PASS RX 48 phase/rate cases, maximum frame, four malformed cases and rearm");
        $finish;
    end

    initial begin
        #10000000000;
        $fatal(1, "test timeout");
    end
endmodule
