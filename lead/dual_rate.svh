    bit done;
    initial begin
        integer file_id, changed;
        reg [7:0] addr;
        reg [31:0] data;
        if (!$value$plusargs("program=%s", program_path)) $fatal(1, "Missing program");
        file_id = $fopen(program_path, "r");
        if (!file_id) $fatal(1, "Missing file");
        peer_enable[6] = 1;
        peer_out[6] = 1;
        repeat (8) @(negedge clk);
        rst_n = 1;
        repeat (8) @(negedge clk);
        while ($fscanf(file_id, "%h %h", addr, data) == 2) write_reg(addr, data);
        $fclose(file_id);
        fork
            begin
                fault_sequence(ticks_us(8), ticks_us(4), changed);
                done = 1;
            end
            begin
                while (!done)
                    for (integer lane=0; lane<2; lane++) begin
                        read_reg(16*lane+6, data);
                        if (data[8:6] !== 0) $fatal(1, "FIFO fault %h", data);
                        if (data[5:3] != 0) begin
                            read_reg(16*lane+7, data);
                            $display("RX %0d %0d %0d", cycle, lane, data);
                        end
                    end
            end
        join
        for (integer lane=0; lane<2; lane++) begin
            read_reg(16*lane+4, data);
            if (data[31:16] !== 0) $fatal(1, "Dropped lane events");
            $display("COUNTERS %d %h", lane, data);
        end
        $display("Trace complete");
        $finish;
    end
