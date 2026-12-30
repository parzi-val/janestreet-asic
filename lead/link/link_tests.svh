    // Poll only between bursts. No access to the DUT's internal signals.
    task automatic link_stress;
        integer training, period;
        reg [31:0] status;
        reg [15:0] stamp;
        peer_enable[6] = 1;
        peer_out[6] = 1;
        period = ticks_us(5)/2;
        write_reg(CONTROL, 1);
        write_reg(8'h38, 1);
        read_reg(8'h38, status);
        if (status !== 2) $fatal(1, "Receiver lost its memory while active");
        write_reg(8'h42, 0); // Busy configuration writes must not take effect.
        // Fill all 64 records, discard exactly one, then drain the ring.
        for (integer j=0; j<64; j++)
            send_frame(8'(j), 8'(~j), period, 0, 0, training);
        read_reg(STATUS, status);
        if (status !== 32'h407) $fatal(1, "Expected full ring, got %h", status);
        read_reg(DROPPED, status);
        if (status !== 1) $fatal(1, "Expected one dropped report, got %h", status);
        for (integer j=0; j<64; j++) begin
            read_reg(EVENT, status);
            if (j == 0 && status !== {16'd1,16'(period)}) $fatal(1, "Lost initial rate");
            if (j != 0 && status !== {16'd2,8'(j-1),8'(~(j-1))})
                $fatal(1, "Overwrote slot %d with %h", j, status);
        end
        send_frame(64, 8'hfe, period, 0, 0, training);
        read_reg(EVENT, status);
        if (status !== 32'h240fe) $fatal(1, "Ring wrap failed %h", status);
        write_reg(CONTROL, 2);
        write_reg(8'h38, 0);
        read_reg(8'h38, status);
        if (status !== 0) $fatal(1, "Receiver did not relinquish SRAM");
        write_reg(8'h38, 2);
        write_reg(CONTROL, 1);
        send_frame(8'hff, 8'hff, ticks_us(10), 0, 0, training);
        check_event(1, 16'(ticks_us(10)), stamp);
        check_event(2, 16'hffff, stamp);
        check_empty();
    endtask

    task automatic link_recovery;
        integer training, period;
        reg [15:0] stamp;
        reg [7:0] bad_crc;
        peer_enable[6] = 1;
        peer_out[6] = 1;
        write_reg(CONTROL, 1);
        period = ticks_us(6) + 7;
        // Reject an out-of-range training period, then a false start bit.
        send_frame(1, 2, ticks_us(2), 0, 0, training);
        peer_out[6] = 0;
        #(TICK*ticks_us(180));
        peer_out[6] = 1;
        #(TICK*period*2);
        uart_byte(8'h55, period, 0, 0);
        peer_out[6] = 0;
        #(TICK*(period/4));
        peer_out[6] = 1;
        #(TICK*period);
        send_frame(8'hfe, 8'h32, period, 0, 0, training);
        // A checksum fault at another rate must not change the verified rate.
        send_frame(8'hff, 8'h11, ticks_us(4), 1, 0, training);
        send_frame(8'hff, 8'h33, period, 0, 0, training);
        send_frame(0, 8'h34, period, 0, 0, training);
        send_frame(8'h80, 8'h35, period, 0, 0, training);
        send_frame(1, 8'h36, period, 0, 0, training); // Exactly 128 behind expected.
        check_event(5, 1, stamp);
        check_event(5, 1, stamp);
        check_event(1, 16'(period), stamp);
        check_event(2, 16'hfe32, stamp);
        bad_crc = crc_step(crc_step(0, 8'hff), 8'h11) ^ 1;
        check_event(4, {8'b0,bad_crc}, stamp);
        check_event(2, 16'hff33, stamp);
        check_event(2, 16'h0034, stamp);
        check_event(3, 16'h017f, stamp);
        check_event(2, 16'h8035, stamp);
        check_event(7, 16'h0001, stamp);
        check_empty();
    endtask
