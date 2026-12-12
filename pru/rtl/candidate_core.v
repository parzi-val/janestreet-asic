module candidate_core (
    input wire clk,
    input wire rst_n,
    input wire host_wr,
    input wire host_rd,
    input wire [7:0] host_addr,
    input wire [31:0] host_wdata,
    output reg [31:0] host_rdata,
    input wire [7:0] gpio_in,
    output reg [7:0] gpio_out,
    output reg [7:0] gpio_oe
);
    localparam CTL = 8'h00, STATUS = 8'h01, PROG_ADDR = 8'h02,
               PROG_DATA = 8'h03, TX = 8'h04, RX = 8'h05;
    localparam [6:0] PROGRAM_DEPTH = 7'd96;

    reg [15:0] program_words [0:PROGRAM_DEPTH-1];
    reg [6:0] program_addr;
    reg [6:0] pc;
    reg [7:0] registers [0:7];
    reg [11:0] delay_cycles;
    reg running, fault, zero, carry;
    integer register_index;

    wire [15:0] instruction = program_words[pc];
    wire [3:0] opcode = instruction[15:12];
    wire [2:0] rd = instruction[11:9];
    wire [2:0] rs = instruction[8:6];
    wire [7:0] operand = instruction[7:0];
    wire [7:0] lhs = registers[rd];
    wire [7:0] rhs = registers[rs];
    wire [3:0] io_function = instruction[11:8];
    wire [2:0] io_index = instruction[2:0];
    wire [7:0] io_mask = 8'b1 << io_index;

    wire control_write = host_wr && host_addr == CTL;
    wire stop = control_write && host_wdata[1];
    wire start = control_write && host_wdata[0] && !stop;
    wire cpu_active = running && pc < PROGRAM_DEPTH && delay_cycles == 0 && !stop && !start;
    wire tx_push = host_wr && host_addr == TX;
    wire rx_pop = host_rd && host_addr == RX;
    wire tx_pop = cpu_active && opcode == 4'h5 && io_function == 4'h9;
    wire rx_push = cpu_active && opcode == 4'h5 && io_function == 4'h8;
    wire tx_empty, tx_full, rx_empty, rx_full;
    wire [7:0] tx_data, rx_data;

    pru_fifo tx_fifo (
        .clk(clk), .rst_n(rst_n), .push(tx_push), .pop(tx_pop),
        .data_in(host_wdata[7:0]), .data_out(tx_data),
        .empty(tx_empty), .full(tx_full)
    );
    pru_fifo rx_fifo (
        .clk(clk), .rst_n(rst_n), .push(rx_push), .pop(rx_pop),
        .data_in(registers[io_index]), .data_out(rx_data),
        .empty(rx_empty), .full(rx_full)
    );

    always @* begin
        host_rdata = 0;
        case (host_addr)
            STATUS: host_rdata[3:0] = {fault, !rx_empty, !tx_full, running};
            PROG_ADDR: host_rdata[6:0] = program_addr;
            RX: host_rdata[7:0] = rx_empty ? 8'b0 : rx_data;
            default: host_rdata = 0;
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n)
            program_addr <= 0;
        else if (host_wr && !running) begin
            if (host_addr == PROG_ADDR)
                program_addr <= host_wdata[6:0];
            else if (host_addr == PROG_DATA && program_addr < PROGRAM_DEPTH) begin
                program_words[program_addr] <= host_wdata[15:0];
                program_addr <= program_addr == PROGRAM_DEPTH - 1'b1
                    ? 7'b0 : program_addr + 1'b1;
            end
        end
    end

    reg [8:0] result;
    reg alu_carry;
    always @* begin
        result = {1'b0, lhs};
        alu_carry = carry;
        case (opcode)
            4'h1: result = {1'b0, operand};
            4'h2: begin
                case (instruction[3:0])
                    4'h0: result = {1'b0, rhs};
                    4'h1: begin
                        result = {1'b0, lhs} + {1'b0, rhs};
                        alu_carry = result[8];
                    end
                    4'h2: begin
                        result = {1'b0, lhs} - {1'b0, rhs};
                        alu_carry = !result[8];
                    end
                    4'h3: result = {1'b0, lhs & rhs};
                    4'h4: result = {1'b0, lhs | rhs};
                    4'h5: result = {1'b0, lhs ^ rhs};
                    4'h6: begin
                        result = {1'b0, lhs[6:0], 1'b0};
                        alu_carry = lhs[7];
                    end
                    4'h7: begin
                        result = {2'b0, lhs[7:1]};
                        alu_carry = lhs[0];
                    end
                    4'h8: begin
                        result = {1'b0, lhs[6:0], carry};
                        alu_carry = lhs[7];
                    end
                    4'h9: begin
                        result = {1'b0, carry, lhs[7:1]};
                        alu_carry = lhs[0];
                    end
                    default: result = {1'b0, lhs};
                endcase
            end
            4'h3: result = {1'b0, lhs & operand};
            4'h4: begin
                result = {1'b0, lhs} + {1'b0, operand};
                alu_carry = result[8];
            end
            4'ha: result = {1'b0, lhs | operand};
            4'hb: result = {1'b0, lhs ^ operand};
            default: result = {1'b0, lhs};
        endcase
    end

    reg branch_taken;
    always @* begin
        case (rd)
            3'h0: branch_taken = 1;
            3'h1: branch_taken = zero;
            3'h2: branch_taken = !zero;
            3'h3: branch_taken = carry;
            3'h4: branch_taken = !carry;
            3'h5: branch_taken = tx_empty;
            3'h6: branch_taken = !tx_empty;
            3'h7: branch_taken = rx_full;
        endcase
    end

    wire [6:0] next_pc = pc + 1'b1;
    always @(posedge clk) begin
        if (!rst_n || start) begin
            pc <= 0;
            delay_cycles <= 0;
            running <= rst_n && start;
            fault <= 0;
            zero <= 0;
            carry <= 0;
            gpio_out <= 0;
            gpio_oe <= 0;
            for (register_index = 0; register_index < 8; register_index = register_index + 1)
                registers[register_index] <= 0;
        end else begin
            if (tx_push && tx_full)
                fault <= 1;
            if (stop) begin
                running <= 0;
                gpio_oe <= 0;
            end else if (running) begin
                if (delay_cycles != 0)
                    delay_cycles <= delay_cycles - 1'b1;
                else if (pc >= PROGRAM_DEPTH) begin
                    running <= 0;
                    gpio_oe <= 0;
                    fault <= 1;
                end else begin
                    pc <= next_pc;
                    case (opcode)
                        4'h0: begin
                            if (operand != 0) begin
                                running <= 0;
                                gpio_oe <= 0;
                                if (operand != 1)
                                    fault <= 1;
                            end
                        end
                        4'h1, 4'h2, 4'h3, 4'h4, 4'ha, 4'hb: begin
                            registers[rd] <= result[7:0];
                            zero <= result[7:0] == 0;
                            carry <= alu_carry;
                        end
                        4'h5: begin
                            case (io_function)
                                4'h0: gpio_out <= gpio_out | operand;
                                4'h1: gpio_out <= gpio_out & ~operand;
                                4'h2: gpio_out <= gpio_out ^ operand;
                                4'h3: gpio_oe <= gpio_oe | operand;
                                4'h4: gpio_oe <= gpio_oe & ~operand;
                                4'h5: gpio_out <= (gpio_out & ~io_mask) | ({8{carry}} & io_mask);
                                4'h6: carry <= gpio_in[io_index];
                                4'h8: if (rx_full) pc <= pc;
                                4'h9: begin
                                    if (tx_empty) pc <= pc;
                                    else begin
                                        registers[io_index] <= tx_data;
                                        zero <= tx_data == 0;
                                    end
                                end
                                4'ha: begin
                                    registers[io_index] <= gpio_in;
                                    zero <= gpio_in == 0;
                                end
                                4'hb: gpio_out <= registers[io_index];
                                4'hc: gpio_oe <= registers[io_index];
                                default: begin
                                    running <= 0;
                                    gpio_oe <= 0;
                                    fault <= 1;
                                end
                            endcase
                        end
                        4'h6: if (branch_taken) pc <= instruction[6:0];
                        4'h7: delay_cycles <= instruction[11:0];
                        4'h8: begin
                            registers[rd] <= {1'b0, next_pc};
                            pc <= instruction[6:0];
                        end
                        4'h9: pc <= lhs[6:0];
                        default: begin
                            running <= 0;
                            gpio_oe <= 0;
                            fault <= 1;
                        end
                    endcase
                end
            end
        end
    end
endmodule

module pru_fifo (
    input wire clk,
    input wire rst_n,
    input wire push,
    input wire pop,
    input wire [7:0] data_in,
    output wire [7:0] data_out,
    output wire empty,
    output wire full
);
    reg [7:0] data [0:3];
    reg [1:0] write_ptr, read_ptr;
    reg [2:0] count;
    wire write_byte = push && !full;
    wire read_byte = pop && !empty;

    assign empty = count == 0;
    assign full = count == 4;
    assign data_out = data[read_ptr];

    always @(posedge clk) begin
        if (!rst_n) begin
            write_ptr <= 0;
            read_ptr <= 0;
            count <= 0;
        end else begin
            if (write_byte) begin
                data[write_ptr] <= data_in;
                write_ptr <= write_ptr + 1'b1;
            end
            if (read_byte)
                read_ptr <= read_ptr + 1'b1;
            case ({write_byte, read_byte})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: ;
            endcase
        end
    end
endmodule
