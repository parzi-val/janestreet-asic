    // Drive a minimum-length 8N1 byte on any protocol pin.
    task automatic link_uart(input integer pin, period, input [7:0] value);
        peer_out[pin] = 0;
        #(TICK * period);
        for (integer j=0; j<8; j++) begin
            peer_out[pin] = value[j];
            #(TICK * period);
        end
        peer_out[pin] = 1;
        #(TICK * period);
    endtask

    function automatic [7:0] link_crc(input [7:0] seq, payload, polynomial);
        reg [7:0] value;
        reg [7:0] bytes [2];
        value = 0;
        bytes[0] = seq;
        bytes[1] = payload;
        for (integer b=0; b<2; b++)
            for (integer j=0; j<8; j++)
                value = (value >> 1) ^ ((value[0] ^ bytes[b][j]) ? polynomial : 8'h00);
        return value;
    endfunction

    task automatic link_break(input integer pin, break_length, high_length);
        @(negedge clk);
        #2;
        peer_out[pin] = 0;
        #(TICK * break_length);
        peer_out[pin] = 1;
        #(TICK * high_length);
    endtask

    task automatic link_frame(input integer pin, period, break_length,
                              input [7:0] seq, payload, polynomial);
        link_break(pin, break_length, period * 2);
        link_uart(pin, period, 8'h55);
        link_uart(pin, period, seq);
        link_uart(pin, period, payload);
        link_uart(pin, period, link_crc(seq, payload, polynomial));
    endtask

    task automatic link_overlap;
        localparam integer PIN = 2, FRAMES = 18;
        localparam [7:0] POLYNOMIAL = 8'he0;
        integer period;
        reg [31:0] item, status;
        reg [15:0] previous, stamp;
        bit wrapped;
        period = ticks_us(5) / 2;
        peer_enable[PIN] = 1;
        peer_out[PIN] = 1;
        write_reg(8'h42, {1'b0, POLYNOMIAL, 3'(PIN), 10'(period), 10'(period)});
        write_reg(CONTROL, 1);
        fork
            begin
                for (integer j=0; j<FRAMES; j++)
                    link_frame(PIN, period, ticks_us(160), 8'(j), 8'(j ^ 8'h35), POLYNOMIAL);
            end
            begin
                wrapped = 0;
                for (integer j=0; j<=FRAMES; j++) begin
                    do read_reg(STATUS, status); while (status[1] !== 1'b1);
                    read_reg(EVENT, item);
                    if (j == 0 && item !== {16'd1, 16'(period)})
                        $fatal(1, "Wrong period with custom pin and polynomial %h", item);
                    if (j != 0 && item !== {16'd2, 8'(j-1), 8'((j-1) ^ 8'h35)})
                        $fatal(1, "Concurrent host reader received wrong packet %d: %h", j-1, item);
                    read_reg(STAMP, status);
                    stamp = status[15:0];
                    if (status[31:16] !== 0) $fatal(1, "Timestamp upper bits %h", status);
                    if (j == 1 && 16'(stamp - previous) !== 16'd3)
                        $fatal(1, "Rate and packet timestamps not three clocks apart");
                    // The first packet follows its rate report through the SRAM writer.
                    if (j > 1 && 16'(stamp - previous) !==
                        16'(ticks_us(160) + 42 * period + 1 - (j == 2 ? 2 : 0)))
                        $fatal(1, "Wrong packet timestamp delta %0d", 16'(stamp - previous));
                    if (j > 0 && stamp < previous) wrapped = 1;
                    previous = stamp;
                end
                if (!wrapped) $fatal(1, "Timestamp wrap not exercised");
            end
        join
        check_empty();
    endtask

    task automatic link_reset;
        integer period;
        reg [15:0] stamp;
        reg [31:0] status;
        period = ticks_us(4);
        peer_enable[6] = 1;
        peer_out[6] = 1;
        write_reg(CONTROL, 1);
        link_frame(6, period, ticks_us(160), 8'h33, 8'h87, 8'h8c);
        read_reg(STATUS, status);
        if (status !== 32'h23) $fatal(1, "Missing unread records before reset %h", status);
        link_break(6, ticks_us(160), period * 2);
        link_uart(6, period, 8'h55);
        peer_out[6] = 0;
        #(TICK * period / 4);
        rst_n = 0;
        ui = 0;
        repeat (6) @(negedge clk);
        if (uo !== 0 || oe !== 0) $fatal(1, "Reset failed to release outputs");
        peer_out[6] = 1;
        rst_n = 1;
        repeat (6) @(negedge clk);
        read_reg(8'h38, status);
        if (status !== 0) $fatal(1, "Reset did not select Resident %h", status);
        write_reg(8'h38, 2);
        write_reg(CONTROL, 1);
        read_reg(STATUS, status);
        if (status !== 0) $fatal(1, "Reset retained configuration or records %h", status);
        read_reg(STAMP, status);
        if (status !== 0) $fatal(1, "Reset retained old timestamp %h", status);
        write_reg(8'h42, {1'b0, 8'h8c, 3'd6, 10'(ticks_us(10)), 10'(ticks_us(5)/2)});
        write_reg(8'h43, {16'(ticks_us(900)), 16'(ticks_us(160))});
        write_reg(CONTROL, 1);
        link_frame(6, period, ticks_us(160), 8'h02, 8'h11, 8'h8c);
        check_event(1, 16'(period), stamp);
        check_event(2, 16'h0211, stamp);
        check_empty();
    endtask

    task automatic link_silence_edge;
        reg [15:0] stamp;
        reg [31:0] status;
        peer_enable[6] = 1;
        peer_out[6] = 1;
        write_reg(8'h42, {1'b0, 8'h8c, 3'd6, 10'd16, 10'd16});
        write_reg(8'h43, {16'd257, 16'd256});
        write_reg(CONTROL, 1);
        link_frame(6, 16, 256, 8'h21, 8'h42, 8'h8c);
        link_break(6, 256, 0);
        check_event(1, 16'd16, stamp);
        check_event(2, 16'h2142, stamp);
        repeat (512) @(negedge clk);
        check_event(5, 1, stamp);
        read_reg(STATUS, status);
        if (status[1] !== 1'b1) $fatal(1, "Malformed training suppressed the silence report");
        check_event(6, 16'h0021, stamp);
        check_empty();
    endtask

    task automatic link_stop_edge;
        integer period;
        reg [15:0] stamp;
        reg [31:0] status;
        reg [3:0] unused;
        event crc_begins;
        period = ticks_us(4);
        peer_enable[6] = 1;
        peer_out[6] = 1;
        write_reg(CONTROL, 1);
        link_frame(6, period, ticks_us(160), 8'h00, 8'h42, 8'h8c);
        check_event(1, 16'(period), stamp);
        check_event(2, 16'h0042, stamp);

        fork
            begin
                link_break(6, ticks_us(160), 2 * period);
                link_uart(6, period, 8'h55);
                link_uart(6, period, 8'h02);
                link_uart(6, period, 8'h43);
                -> crc_begins;
                link_uart(6, period, link_crc(8'h02, 8'h43, 8'h8c));
            end
            begin
                @crc_begins;
                beat(1, 1, unused);
                beat(0, CONTROL[3:0], unused);
                beat(0, CONTROL[7:4], unused);
                beat(0, 2, unused);
                repeat (6) beat(0, 0, unused);
            end
            begin
                @crc_begins;
                // The last nibble commits just after the gap report starts.
                #(TICK * (period / 2 + 9 * period));
                beat(0, 0, unused);
            end
        join
        read_reg(STATUS, status);
        if (status[0] !== 0) $fatal(1, "Tightly timed STOP did not stop receiver");
        check_event(3, 16'h0101, stamp);
        read_reg(STATUS, status);
        if (status[1] !== 1'b1) $fatal(1, "STOP published a gap without its verified packet");
        check_event(2, 16'h0243, stamp);
        check_empty();
    endtask
