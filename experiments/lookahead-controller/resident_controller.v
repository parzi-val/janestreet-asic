`default_nettype none

module resident_controller (
    input  wire        clk, rst_n,
    input  wire        host_wr, host_rd,
    input  wire [7:0]  host_addr,
    input  wire [31:0] host_wdata,
    output wire [31:0] host_rdata,
    input  wire [7:0]  gpio_in,
    output wire [7:0]  gpio_out, gpio_oe
);
`ifdef AUTONOMOUS_ETHERNET
    reg [2:0] mode;
`else
    reg [1:0] mode;
`endif
    wire ethernet_mode = mode == 4;
    wire ethernet_busy, ethernet_wr, ethernet_rd;
    wire [7:0] ethernet_addr;
    wire [15:0] ethernet_data;
    wire [1:0] ethernet_pair;
    wire [31:0] ethernet_result;
    wire controller_mode = mode == 1;
    wire link_mode = mode == 2;
    wire usb_mode = mode == 3;
    wire usb_busy;
    wire [7:0] usb_out, usb_oe;
    wire [31:0] usb_result;
    wire link_busy, link_wr, link_rd;
    wire [7:0] link_addr;
    wire [15:0] link_data, link_q;
    wire [31:0] link_result;
    wire mode_register = host_addr == 8'h38;
    wire resident_access = !mode_register && mode == 0;
    wire controller_access = !mode_register && controller_mode;
    wire resident_busy, controller_busy;
    wire [7:0] resident_out, resident_oe, controller_out, controller_oe;
    wire [31:0] resident_read, controller_read;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            mode <= 0;
        else if (host_wr && mode_register && !resident_busy && !controller_busy && !link_busy && !link_wr && !usb_busy &&
                 !ethernet_busy &&
                 resident_oe == 0 && controller_oe == 0 && usb_oe == 0)
`ifdef AUTONOMOUS_ETHERNET
            mode <= host_wdata[2:0] <= 4 ? host_wdata[2:0] : 3'd0;
`elsif AUTONOMOUS_USB
            mode <= host_wdata[1:0];
`else
            mode <= host_wdata[1:0] == 3 ? 0 : host_wdata[1:0];
`endif
    end

    assign gpio_out = ethernet_mode ? {6'b0, ethernet_pair} :
                      usb_mode ? usb_out : controller_mode ? controller_out : resident_out;
    assign gpio_oe = ethernet_mode ? (ethernet_busy ? 8'h03 : 8'h00) :
                     usb_mode ? usb_oe : controller_mode ? controller_oe : resident_oe;
    assign host_rdata = mode_register ? mode :
                        ethernet_mode ? ethernet_result :
                        usb_mode ? usb_result :
                        link_mode ? link_result :
                        controller_mode ? controller_read : resident_read;

    wire link_clk;
`ifdef IHP_CONTROLLER_GATE
    sg13cmos5l_lgcp_1 link_gate (.CLK(clk), .GATE(link_mode), .GCLK(link_clk));
`else
    reg link_enable;
    always @* if (!clk) link_enable = link_mode;
    assign link_clk = clk && link_enable;
`endif
    link_rx receiver (
        .clk(link_clk), .rst_n(rst_n), .gpio(gpio_in),
        .wr(host_wr && link_mode), .rd(host_rd && link_mode),
        .addr(host_addr), .data(host_wdata), .result(link_result),
        .running(link_busy), .mem_wr(link_wr), .mem_rd(link_rd),
        .mem_addr(link_addr), .mem_data(link_data), .mem_q(link_q)
    );

`ifdef AUTONOMOUS_USB
    wire usb_clk;
`ifdef IHP_CONTROLLER_GATE
    sg13cmos5l_lgcp_1 usb_gate (.CLK(clk), .GATE(usb_mode), .GCLK(usb_clk));
`else
    reg usb_enable;
    always @* if (!clk) usb_enable = usb_mode;
    assign usb_clk = clk && usb_enable;
`endif
    usb_in_nak usb (
        .clk(usb_clk), .rst_n(rst_n), .wr(host_wr && usb_mode),
        .addr(host_addr), .data(host_wdata), .result(usb_result),
        .running(usb_busy), .gpio_in(gpio_in), .gpio_out(usb_out), .gpio_oe(usb_oe)
    );
`else
    assign usb_busy = 0;
    assign usb_out = 0;
    assign usb_oe = 0;
    assign usb_result = 0;
`endif

`ifdef AUTONOMOUS_ETHERNET
    wire ethernet_clk;
`ifdef IHP_CONTROLLER_GATE
    sg13cmos5l_lgcp_1 ethernet_gate (.CLK(clk), .GATE(ethernet_mode), .GCLK(ethernet_clk));
`else
    reg ethernet_enable;
    always @* if (!clk) ethernet_enable = ethernet_mode;
    assign ethernet_clk = clk && ethernet_enable;
`endif
    ethernet_host ethernet (
        .clk(ethernet_clk), .rst_n(rst_n),
        .wr(host_wr && ethernet_mode), .rd(host_rd && ethernet_mode),
        .addr(host_addr), .data(host_wdata), .result(ethernet_result),
        .running(ethernet_busy), .rx_p(gpio_in[2]), .rx_n(gpio_in[3]),
        .tx_p(ethernet_pair[0]), .tx_n(ethernet_pair[1]),
        .mem_wr(ethernet_wr), .mem_rd(ethernet_rd), .mem_addr(ethernet_addr),
        .mem_data(ethernet_data), .mem_q(link_q)
    );
`else
    assign ethernet_busy = 0;
    assign ethernet_wr = 0;
    assign ethernet_rd = 0;
    assign ethernet_addr = 0;
    assign ethernet_data = 0;
    assign ethernet_pair = 0;
    assign ethernet_result = 0;
`endif

    resident_rules_core resident (
        .link_mode(link_mode || ethernet_mode),
        .link_wr(ethernet_mode ? ethernet_wr : link_wr),
        .link_rd(ethernet_mode ? ethernet_rd : link_rd),
        .link_addr(ethernet_mode ? ethernet_addr : link_addr),
        .link_data(ethernet_mode ? ethernet_data : link_data), .link_q(link_q),
        .clk(clk), .rst_n(rst_n), .gpio_in(gpio_in),
        .host_wr(host_wr && resident_access), .host_rd(host_rd && resident_access),
        .host_addr(host_addr), .host_wdata(host_wdata), .host_rdata(resident_read),
        .gpio_out(resident_out), .gpio_oe(resident_oe), .busy(resident_busy)
    );

    // The integrated gate latches the registered enable during the low phase.
    wire controller_clk;
`ifdef IHP_CONTROLLER_GATE
    sg13cmos5l_lgcp_1 controller_gate (
        .CLK(clk), .GATE(controller_mode), .GCLK(controller_clk)
    );
`else
    reg latched_enable;
    always @* if (!clk) latched_enable = controller_mode;
    assign controller_clk = clk && latched_enable;
`endif

    candidate_core controller (
        .clk(controller_clk), .rst_n(rst_n), .gpio_in(gpio_in),
        .host_wr(host_wr && controller_access), .host_rd(host_rd && controller_access),
        .host_addr(host_addr), .host_wdata(host_wdata), .host_rdata(controller_read),
        .gpio_out(controller_out), .gpio_oe(controller_oe), .busy(controller_busy)
    );
endmodule

`default_nettype wire
