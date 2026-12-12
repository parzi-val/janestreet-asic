`default_nettype none

module pio_lane (
    input wire clk,
    input wire rst_n,
    input wire host_wr,
    input wire host_rd,
    input wire [3:0] host_offset,
    input wire [19:0] host_wdata,
    output reg [31:0] host_rdata,
    input wire [7:0] gpio_in,
    input wire [7:0] gpio_prev,
    input wire [31:0] ticks,
    output reg [7:0] gpio_out,
    output reg [7:0] gpio_oe,
    output reg running
);
    localparam [3:0] OP_HALT = 0, OP_SET = 1, OP_OUT = 2, OP_IN = 3,
        OP_WAIT = 4, OP_JMP = 5, OP_DELAY = 6, OP_PULL = 7, OP_PUSH = 8,
        OP_SETX = 9, OP_SETY = 10, OP_MOV = 11, OP_CALL = 12,
        OP_RET = 13, OP_EVENT = 14, OP_TIMEOUT = 15;

    reg [19:0] program_mem [0:63];
    reg [5:0] prog_addr, entry_addr, pc;
    reg [5:0] return_addr;
    reg return_valid;
    reg [31:0] osr, isr, scratch;
    reg [7:0] x, y;
    reg [15:0] stalled_cycles, wait_limit;
    reg [31:0] timestamp;
    reg [7:0] fault;

    reg [7:0] tx_mem [0:3];
    reg [7:0] rx_mem [0:3];
    reg [1:0] tx_read, tx_write, rx_read, rx_write;
    reg [2:0] tx_count, rx_count;

    wire [19:0] insn = program_mem[pc];
    wire [3:0] op = insn[19:16];
    wire [2:0] pin_idx = insn[2:0];
    wire [4:0] shift_bit = insn[8:4];
    wire [31:0] shift_mask = 32'h1 << shift_bit;
    wire [7:0] pin_mask = 8'h1 << pin_idx;
    wire out_bit = osr[shift_bit] ^ insn[10];
    wire sample = gpio_in[pin_idx];
    wire previous_sample = gpio_prev[pin_idx];
    wire prog_write = host_wr && host_offset == 4'h3 && !running;
    wire start = host_wr && host_offset == 4'h0 && host_wdata[0] && !host_wdata[1];
    wire stop = host_wr && host_offset == 4'h0 && host_wdata[1];
    wire clear_fifo = host_wr && host_offset == 4'h0 && host_wdata[2] && !running;
    wire execute = running && !start && !stop;
    wire tx_pop = execute && op == OP_PULL && tx_count != 0;
    wire tx_push = host_wr && host_offset == 4'h4 && (tx_count != 4 || tx_pop);
    wire rx_pop = host_rd && host_offset == 4'h5 && rx_count != 0;
    wire rx_push = execute && op == OP_PUSH && (rx_count != 4 || rx_pop);
    reg wait_match, jump_match;
    reg [7:0] set_out, set_oe;
    integer pin;
    reg [31:0] mov_source, mov_value;

    always @* begin
        for (pin = 0; pin < 8; pin = pin + 1) begin
            set_out[pin] = insn[2*pin+1] ? insn[2*pin] : gpio_out[pin];
            set_oe[pin] = (insn[2*pin+1] || insn[2*pin]) ? insn[2*pin+1] : gpio_oe[pin];
        end
        case (insn[4:3])
            2'd0: wait_match = !sample;
            2'd1: wait_match = sample;
            2'd2: wait_match = sample && !previous_sample;
            2'd3: wait_match = !sample && previous_sample;
        endcase
        case (insn[8:6])
            3'd0: jump_match = 1'b1;
            3'd1: jump_match = !gpio_in[insn[11:9]];
            3'd2: jump_match = gpio_in[insn[11:9]];
            3'd3: jump_match = x > 1;
            3'd4: jump_match = y > 1;
            3'd5: jump_match = osr[0];
            3'd6: jump_match = isr[0];
            3'd7: jump_match = fault != 0;
        endcase
        case (insn[3:2])
            2'd0: mov_source = osr;
            2'd1: mov_source = isr;
            2'd2: mov_source = scratch;
            2'd3: mov_source = 0;
        endcase
        case (insn[5:4])
            2'd0: mov_value = mov_source;
            2'd1: mov_value = {mov_source[30:0], 1'b0};
            2'd2: mov_value = {mov_source[30:0], 1'b1};
            2'd3: mov_value = {1'b0, mov_source[31:1]};
        endcase

        host_rdata = 0;
        case (host_offset)
            4'h1: host_rdata = {28'b0, fault != 0, rx_count != 0, tx_count != 4, running};
            4'h2: host_rdata = {26'b0, prog_addr};
            4'h5: if (rx_count != 0) host_rdata = {24'b0, rx_mem[rx_read]};
            4'h6: host_rdata = {26'b0, entry_addr};
            4'h7: host_rdata = timestamp;
            4'h8: host_rdata = {12'b0, pc, rx_count, tx_count, fault};
            default: host_rdata = 0;
        endcase
    end

    always @(posedge clk) begin
        if (prog_write) program_mem[prog_addr] <= host_wdata;
        if (tx_push) tx_mem[tx_write] <= host_wdata[7:0];
        if (rx_push) rx_mem[rx_write] <= isr[7:0];
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_read <= 0;
            tx_write <= 0;
            rx_read <= 0;
            rx_write <= 0;
            tx_count <= 0;
            rx_count <= 0;
        end else if (clear_fifo) begin
            tx_read <= 0;
            tx_write <= 0;
            rx_read <= 0;
            rx_write <= 0;
            tx_count <= 0;
            rx_count <= 0;
        end else begin
            if (tx_push) tx_write <= tx_write + 1'b1;
            if (tx_pop) tx_read <= tx_read + 1'b1;
            if (rx_push) rx_write <= rx_write + 1'b1;
            if (rx_pop) rx_read <= rx_read + 1'b1;
            case ({tx_push, tx_pop})
                2'b10: tx_count <= tx_count + 1'b1;
                2'b01: tx_count <= tx_count - 1'b1;
                default: tx_count <= tx_count;
            endcase
            case ({rx_push, rx_pop})
                2'b10: rx_count <= rx_count + 1'b1;
                2'b01: rx_count <= rx_count - 1'b1;
                default: rx_count <= rx_count;
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            prog_addr <= 0;
            entry_addr <= 0;
            pc <= 0;
            return_addr <= 0;
            return_valid <= 0;
            osr <= 0;
            isr <= 0;
            scratch <= 0;
            x <= 0;
            y <= 0;
            stalled_cycles <= 0;
            wait_limit <= 0;
            timestamp <= 0;
            fault <= 0;
            gpio_out <= 0;
            gpio_oe <= 0;
            running <= 0;
        end else begin
            if (host_wr && host_offset == 4'h2 && !running) prog_addr <= host_wdata[5:0];
            if (prog_write) prog_addr <= prog_addr + 1'b1;
            if (host_wr && host_offset == 4'h6 && !running) entry_addr <= host_wdata[5:0];

            if (stop) begin
                running <= 0;
                gpio_oe <= 0;
            end else if (start) begin
                running <= 1;
                pc <= entry_addr;
                return_valid <= 0;
                osr <= 0;
                isr <= 0;
                scratch <= 0;
                x <= 0;
                y <= 0;
                stalled_cycles <= 0;
                wait_limit <= 0;
                timestamp <= 0;
                fault <= 0;
                gpio_out <= 0;
                gpio_oe <= 0;
            end else if (running) begin
                pc <= pc + 1'b1;
                stalled_cycles <= 0;
                case (op)
                    OP_HALT: begin
                        pc <= pc;
                        running <= 0;
                        gpio_oe <= 0;
                    end
                    OP_SET: begin
                        gpio_out <= set_out;
                        gpio_oe <= set_oe;
                    end
                    OP_OUT: begin
                        osr <= insn[3] ? {osr[30:0], 1'b0} : {1'b0, osr[31:1]};
                        if (insn[9])
                            gpio_oe <= (gpio_oe & ~pin_mask) | (out_bit ? pin_mask : 8'b0);
                        else
                            gpio_out <= (gpio_out & ~pin_mask) | (out_bit ? pin_mask : 8'b0);
                    end
                    OP_IN: begin
                        isr <= ((insn[3] ? {isr[30:0], 1'b0} : {1'b0, isr[31:1]})
                                & ~shift_mask) | (sample ? shift_mask : 32'b0);
                    end
                    OP_WAIT: begin
                        if (wait_match) begin
                            timestamp <= ticks;
                        end else if (insn[5] && (wait_limit <= 1 || stalled_cycles >= wait_limit - 16'd1)) begin
                            pc <= insn[11:6];
                            if (fault == 0) fault <= 8'h01;
                        end else begin
                            pc <= pc;
                            if (insn[5]) stalled_cycles <= stalled_cycles + 1'b1;
                        end
                    end
                    OP_JMP: begin
                        if (jump_match) pc <= insn[5:0];
                        if (insn[8:6] == 3'd3 && x != 0) x <= x - 1'b1;
                        if (insn[8:6] == 3'd4 && y != 0) y <= y - 1'b1;
                    end
                    OP_DELAY: begin
                        if (insn[15:0] > 1 && stalled_cycles < insn[15:0] - 16'd1) begin
                            pc <= pc;
                            stalled_cycles <= stalled_cycles + 1'b1;
                        end
                    end
                    OP_PULL: begin
                        if (tx_pop) osr <= {24'b0, tx_mem[tx_read]};
                        else pc <= pc;
                    end
                    OP_PUSH: if (!rx_push) pc <= pc;
                    OP_SETX: x <= insn[7:0];
                    OP_SETY: y <= insn[7:0];
                    OP_MOV: begin
                        case (insn[1:0])
                            2'd0: osr <= mov_value;
                            2'd1: isr <= mov_value;
                            2'd2: scratch <= mov_value;
                            default: begin
                                if (fault == 0) fault <= 8'h02;
                                running <= 0;
                                gpio_oe <= 0;
                            end
                        endcase
                    end
                    OP_CALL: begin
                        if (!return_valid) begin
                            return_addr <= pc + 1'b1;
                            return_valid <= 1;
                            pc <= insn[5:0];
                        end else begin
                            if (fault == 0) fault <= 8'h02;
                            running <= 0;
                            gpio_oe <= 0;
                        end
                    end
                    OP_RET: begin
                        if (return_valid) begin
                            pc <= return_addr;
                            return_valid <= 0;
                        end else begin
                            if (fault == 0) fault <= 8'h02;
                            running <= 0;
                            gpio_oe <= 0;
                        end
                    end
                    OP_EVENT: begin
                        if (!insn[8]) timestamp <= ticks;
                        else if (fault == 0) fault <= insn[7:0];
                    end
                    OP_TIMEOUT: wait_limit <= insn[15:0];
                endcase
            end
        end
    end
endmodule

`default_nettype wire
