`default_nettype none

module reactive_engine (
    input wire clk, rst_n,
    input wire host_wr, host_rd,
    input wire [3:0] host_addr,
    input wire [31:0] host_wdata,
    output reg [31:0] host_rdata,
    input wire [7:0] gpio_in,
`ifdef REACTIVE_EDGE_RX
    input wire edge_rx_ready,
    input wire [2:0] edge_rx_data,
    output wire edge_rx_take,
`endif
    output wire [7:0] gpio_out, gpio_oe,
    output reg running
);
    reg [15:0] scratch [0:15];
    reg [15:0] registers [0:7];
    reg [7:0] program_ptr, pc;
    reg fetch;
    wire [15:0] instruction;

    wire [3:0] opcode = instruction[15:12];
    wire [2:0] rd = instruction[11:9];
    wire [2:0] rs = instruction[8:6];
    wire [15:0] operand_a = registers[rd];
    wire [15:0] operand_b = registers[rs];
    wire [3:0] io_fn = instruction[8:5];
    wire [3:0] condition = instruction[11:8];
    wire [15:0] immediate_sum = operand_a + {{8{instruction[7]}}, instruction[7:0]};

    reg zero, below, last_bit;
    reg fault;
    reg [15:0] clock_tick, last_edge, last_fall;
    reg [7:0] previous_gpio;
    reg [2:0] input_pin, output_pin;
    wire sample = gpio_in[input_pin];
    wire prior_sample = previous_gpio[input_pin];
    wire rising = sample && !prior_sample;
    wire falling = !sample && prior_sample;
    wire edge_seen = io_fn == 4'd2 ? rising :
                     (io_fn == 4'd3 || io_fn == 4'd7) ? falling : rising || falling;

    reg [15:0] timeout_limit, edge_left;
    reg edge_waiting;
    reg [1:0] drive_mode, scheduled_mode;
    reg scheduled;
    reg [15:0] schedule_time;
    wire [15:0] schedule_age = clock_tick - schedule_time;
    wire [15:0] wait_age = clock_tick - operand_a;
    wire action_due = scheduled && !schedule_age[15];
    wire [7:0] pin_mask = 8'h01 << output_pin;
    assign gpio_out = drive_mode == 2'd2 ? pin_mask : 8'h00;
    assign gpio_oe = drive_mode != 0 ? pin_mask : 8'h00;

    reg [35:0] event_mem [0:7];
    reg [2:0] event_read, event_write;
    reg [3:0] event_count;
    reg [15:0] event_dropped, popped_tick;
    wire start = host_wr && host_addr == 0 && host_wdata[0] && !host_wdata[1];
    wire stop = host_wr && host_addr == 0 && host_wdata[1];
    wire active = running && !start && !stop;
    wire write_program = rst_n && host_wr && host_addr == 3 && !running;
    wire read_program = rst_n && active && fetch;
`ifdef REACTIVE_EDGE_RX
    assign edge_rx_take = rst_n && active && !fetch && opcode == 4'hc && edge_rx_ready;
`endif
    wire pop = host_rd && host_addr == 5 && event_count != 0 && !start;
    wire report_event = active && !fetch && opcode == 4'h9;
    wire push = report_event && (event_count != 8 || pop);
    wire [19:0] event_payload = {instruction[8:5], operand_a};
    reg branch_taken;
    reg [15:0] alu;

`ifdef REACTIVE_IHP_SRAM
    RM_IHPSG13_1P_256x16_c2_bm_bist sram (
        .A_CLK(clk), .A_MEN(read_program || write_program), .A_DLY(1'b1),
        .A_WEN(write_program), .A_REN(read_program),
        .A_ADDR(write_program ? program_ptr : pc),
        .A_DIN(host_wdata[15:0]), .A_DOUT(instruction), .A_BM(16'hffff),
        .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
        .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(8'h00),
        .A_BIST_DIN(16'h0000), .A_BIST_BM(16'h0000)
    );
`else
    reg [15:0] program_mem [0:255];
    reg [15:0] fetched_instruction;
    assign instruction = fetched_instruction;
    always @(posedge clk) begin
        if (write_program)
            program_mem[program_ptr] <= host_wdata[15:0];
        if (read_program)
            fetched_instruction <= program_mem[pc];
    end
`endif

    always @* begin
        case (instruction[3:0])
            0: alu = operand_b;
            1: alu = operand_a + operand_b;
            2, 9: alu = operand_a - operand_b;
            3: alu = operand_a ^ operand_b;
            4: alu = operand_a & operand_b;
            5: alu = operand_a | operand_b;
            6: alu = {1'b0, operand_a[15:1]};
            7: alu = {operand_a[14:0], 1'b0};
            8: alu = {last_bit, operand_a[15:1]};
            10: alu = {8'b0, last_bit, operand_a[7:1]};
            11: alu = {operand_a[7:0], operand_a[15:8]};
            default: alu = operand_a;
        endcase
    end

    always @* begin
        case (condition)
            0: branch_taken = 1'b1;
            1: branch_taken = zero;
            2: branch_taken = !zero;
            3: branch_taken = below;
            4: branch_taken = !below;
            5: branch_taken = last_bit;
            6: branch_taken = !last_bit;
            default: branch_taken = 1'b0;
        endcase

        host_rdata = 0;
        case (host_addr)
            1: host_rdata = {24'h0, event_count, scheduled, fault, event_count != 0, running};
            2: host_rdata = {24'h0, program_ptr};
            5: if (event_count != 0) host_rdata = {12'h0, event_mem[event_read][19:0]};
            6: host_rdata = {16'h0, event_dropped};
            7: host_rdata = {16'h0, last_edge};
            8: host_rdata = {16'h0, popped_tick};
            9: host_rdata = {16'h0, clock_tick};
            default: begin end
        endcase
    end

    always @(posedge clk) begin
        if (rst_n && push)
            event_mem[event_write] <= {clock_tick, event_payload};
        if (rst_n && active && !fetch && opcode == 4'hb && instruction[8])
            scratch[instruction[3:0]] <= operand_a;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            program_ptr <= 0;
            event_read <= 0;
            event_write <= 0;
            event_count <= 0;
            event_dropped <= 0;
            popped_tick <= 0;
        end else begin
            if (host_wr && host_addr == 2 && !running)
                program_ptr <= host_wdata[7:0];
            else if (host_wr && host_addr == 3 && !running)
                program_ptr <= program_ptr + 1'b1;

            if (start) begin
                event_read <= 0;
                event_write <= 0;
                event_count <= 0;
                event_dropped <= 0;
                popped_tick <= 0;
            end else begin
                if (push) event_write <= event_write + 1'b1;
                if (pop) begin
                    event_read <= event_read + 1'b1;
                    popped_tick <= event_mem[event_read][35:20];
                end
                if (report_event && !push && event_dropped != 16'hffff)
                    event_dropped <= event_dropped + 1'b1;
                case ({push, pop})
                    2'b10: event_count <= event_count + 1'b1;
                    2'b01: event_count <= event_count - 1'b1;
                    default: begin end
                endcase
            end
        end
    end

    integer index;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            running <= 0;
            fault <= 0;
            pc <= 0;
            fetch <= 1;
            zero <= 0;
            below <= 0;
            last_bit <= 0;
            clock_tick <= 0;
            last_edge <= 0;
            last_fall <= 0;
            previous_gpio <= 0;
            input_pin <= 0;
            output_pin <= 0;
            timeout_limit <= 16'hffff;
            edge_left <= 0;
            edge_waiting <= 0;
            drive_mode <= 0;
            scheduled_mode <= 0;
            scheduled <= 0;
            schedule_time <= 0;
            for (index = 0; index < 8; index = index + 1)
                registers[index] <= 0;
        end else begin
            clock_tick <= clock_tick + 1'b1;
            previous_gpio <= gpio_in;
            if (falling)
                last_fall <= clock_tick;
            if (start || stop) begin
                running <= start;
                pc <= 0;
                fetch <= 1;
                edge_waiting <= 0;
                drive_mode <= 0;
                scheduled <= 0;
                if (start) begin
                    fault <= 0;
                    zero <= 0;
                    below <= 0;
                    last_bit <= 0;
                    input_pin <= 0;
                    output_pin <= 0;
                    last_edge <= 0;
                    timeout_limit <= 16'hffff;
                    for (index = 0; index < 8; index = index + 1)
                        registers[index] <= 0;
                end
            end else if (running) begin
                if (action_due) begin
                    drive_mode <= scheduled_mode;
                    scheduled <= 0;
                end
                if (fetch) begin
                    fetch <= 0;
                end else begin
                    pc <= pc + 1'b1;
                    fetch <= 1;
                    case (opcode)
                        4'h0: case (io_fn)
                            0: begin end
                            1, 2: begin
                                running <= 0;
                                fault <= io_fn == 2;
                                drive_mode <= 0;
                                scheduled <= 0;
                            end
                            3: pc <= operand_a[7:0];
                            default: begin
                                fault <= 1;
                                running <= 0;
                                drive_mode <= 0;
                                scheduled <= 0;
                            end
                        endcase
                        4'h1: registers[rd] <= {8'h0, instruction[7:0]};
                        4'h2: registers[rd][15:8] <= instruction[7:0];
                        4'h3: begin
                            if (instruction[3:0] != 9)
                                registers[rd] <= alu;
                            zero <= alu == 0;
                            if (instruction[3:0] == 2 || instruction[3:0] == 9)
                                below <= operand_a < operand_b;
                            if (instruction[3:0] == 6 || instruction[3:0] == 8 || instruction[3:0] == 10)
                                last_bit <= operand_a[0];
                            if (instruction[3:0] == 7)
                                last_bit <= operand_a[15];
                        end
                        4'h4: begin
                            registers[rd] <= immediate_sum;
                            zero <= immediate_sum == 0;
                        end
                        4'h5: case (io_fn)
                            0: registers[rd] <= clock_tick;
                            1: timeout_limit <= operand_a;
                            2, 3, 4, 7: begin
                                if (edge_seen || (io_fn == 7 && !sample)) begin
                                    registers[rd] <= edge_seen ? clock_tick : last_fall;
                                    last_edge <= edge_seen ? clock_tick : last_fall;
                                    zero <= 0;
                                    last_bit <= sample;
                                    edge_waiting <= 0;
                                end else if (edge_waiting ? edge_left <= 1 : timeout_limit == 0) begin
                                    zero <= 1;
                                    edge_waiting <= 0;
                                end else begin
                                    edge_left <= edge_waiting ? edge_left - 1'b1 : timeout_limit;
                                    edge_waiting <= 1;
                                    pc <= pc;
                                    fetch <= 0;
                                end
                            end
                            5: if (wait_age[15]) begin
                                pc <= pc;
                                fetch <= 0;
                            end
                            6: if (scheduled && !action_due) begin
                                pc <= pc;
                                fetch <= 0;
                            end else if (wait_age[15]) begin
                                schedule_time <= operand_a;
                                scheduled_mode <= instruction[1:0];
                                scheduled <= 1;
                            end else begin
                                drive_mode <= instruction[1:0];
                            end
                            default: begin end
                        endcase
                        4'h6: case (io_fn)
                            0: begin
                                input_pin <= instruction[2:0];
                                last_fall <= clock_tick;
                            end
                            1: begin
                                output_pin <= instruction[2:0];
                                drive_mode <= 0;
                                scheduled <= 0;
                            end
                            2: begin
                                drive_mode <= instruction[1:0];
                                scheduled <= 0;
                            end
                            3: begin
                                registers[rd] <= {15'b0, sample};
                                last_bit <= sample;
                                zero <= !sample;
                            end
                            4: begin
                                drive_mode <= operand_a[0] ? 2'd0 : 2'd1;
                                scheduled <= 0;
                            end
                            default: begin end
                        endcase
                        4'h7: if (branch_taken) pc <= instruction[7:0];
                        4'h8: begin
                            registers[rd] <= {8'h0, pc + 8'd1};
                            pc <= instruction[7:0];
                        end
                        4'h9: begin end
                        4'ha: begin
                            zero <= operand_a == {8'h0, instruction[7:0]};
                            below <= operand_a < {8'h0, instruction[7:0]};
                        end
                        4'hb: if (!instruction[8]) registers[rd] <= scratch[instruction[3:0]];
`ifdef REACTIVE_EDGE_RX
                        4'hc: if (edge_rx_ready) begin
                            registers[rd] <= {13'b0, edge_rx_data};
                            last_bit <= edge_rx_data[1];
                            zero <= edge_rx_data == 0;
                        end else begin
                            pc <= pc;
                            fetch <= 0;
                        end
`endif
                        default: begin
                            fault <= 1;
                            running <= 0;
                            drive_mode <= 0;
                            scheduled <= 0;
                        end
                    endcase
                end
            end
        end
    end
endmodule

`default_nettype wire
