module axi_skid_buffer #(
    parameter int DATA_WIDTH = 32,
    parameter bit FWD_REG    = 1'b1,
    parameter bit BWD_REG    = 1'b1
) (
    input  logic                  clk,
    input  logic                  rst_n,

    // Upstream (Slave) interface
    input  logic                  s_valid,
    output logic                  s_ready,
    input  logic [DATA_WIDTH-1:0] s_data,

    // Downstream (Master) interface
    output logic                  m_valid,
    input  logic                  m_ready,
    output logic [DATA_WIDTH-1:0] m_data
);

    logic                  mid_valid;
    logic                  mid_ready;
    logic [DATA_WIDTH-1:0] mid_data;

    // Stage 1: Backward pipeline (upstream -> mid)
    generate
        if (BWD_REG) begin : gen_bwd_pipe
            axi_skid_bwd_pipe #(
                .DATA_WIDTH (DATA_WIDTH)
            ) u_bwd_pipe (
                .clk     (clk),
                .rst_n   (rst_n),
                .s_valid (s_valid),
                .s_ready (s_ready),
                .s_data  (s_data),
                .m_valid (mid_valid),
                .m_ready (mid_ready),
                .m_data  (mid_data)
            );
        end else begin : gen_bwd_bypass
            assign mid_valid = s_valid;
            assign mid_data  = s_data;
            assign s_ready   = mid_ready;
        end
    endgenerate

    // Stage 2: Forward pipeline (mid -> downstream)
    generate
        if (FWD_REG) begin : gen_fwd_pipe
            axi_skid_fwd_pipe #(
                .DATA_WIDTH (DATA_WIDTH)
            ) u_fwd_pipe (
                .clk     (clk),
                .rst_n   (rst_n),
                .s_valid (mid_valid),
                .s_ready (mid_ready),
                .s_data  (mid_data),
                .m_valid (m_valid),
                .m_ready (m_ready),
                .m_data  (m_data)
            );
        end else begin : gen_fwd_bypass
            assign m_valid   = mid_valid;
            assign m_data    = mid_data;
            assign mid_ready = m_ready;
        end
    endgenerate

endmodule
