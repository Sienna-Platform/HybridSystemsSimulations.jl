function _zero_hosting_operating_costs!(sys)
    modify_ren_curtailment_cost!(sys)
    for g in get_components(ThermalGen, sys)
        set_operation_cost!(g, PSY.ThermalGenerationCost(nothing))
    end
    for g in get_components(HydroGen, sys)
        set_operation_cost!(g, PSY.HydroGenerationCost(nothing))
    end
    for st in get_components(PSY.Storage, sys)
        set_operation_cost!(st, PSY.StorageCost(nothing))
    end
    for hy in get_components(HybridSystem, sys)
        thermal = PSY.get_thermal_unit(hy)
        isnothing(thermal) ||
            set_operation_cost!(thermal, PSY.ThermalGenerationCost(nothing))
        renewable = PSY.get_renewable_unit(hy)
        isnothing(renewable) ||
            set_operation_cost!(renewable, PSY.RenewableGenerationCost(nothing))
        storage = PSY.get_storage(hy)
        isnothing(storage) || set_operation_cost!(storage, PSY.StorageCost(nothing))
    end
    return sys
end

function _hosting_device_model(l_op_ub_pu; attributes_extra = Dict{String, Any}())
    attributes = Dict{String, Any}(
        "l_op_ub" => l_op_ub_pu,
        "cycling" => false,
        "regularization" => false,
        "reservation" => true,
        "energy_target" => false,
    )
    merge!(attributes, attributes_extra)
    return DeviceModel(
        PSY.HybridSystem,
        HybridHostingCapacityDispatch;
        attributes = attributes,
    )
end

function _assert_lop_coefficients(constraints, l_op, expected)
    n = 0
    for con in constraints
        n += 1
        @test JuMP.normalized_coefficient(con, l_op) ≈ expected
    end
    @test n > 0
    return
end

@testset "HybridHostingCapacityDispatch solve LOp > 0" begin
    sys_rts_da = build_system(PSISystems, "modified_RTS_GMLC_DA_sys")
    add_hybrid_to_chuhsi_bus!(sys_rts_da)
    _zero_hosting_operating_costs!(sys_rts_da)
    hybrid = first(get_components(HybridSystem, sys_rts_da))
    # Device limits and l_op_ub are SYSTEM_BASE pu (base_power typically 100).
    l_op_ub_pu = Float64(PSY.get_output_active_power_limits(hybrid).max)
    base_mw = Float64(PSY.get_base_power(sys_rts_da))

    template_uc_dcp = get_uc_dcp_template()
    set_device_model!(template_uc_dcp, _hosting_device_model(l_op_ub_pu))

    m = DecisionModel(
        template_uc_dcp,
        sys_rts_da;
        optimizer = HiGHS_optimizer,
        store_variable_names = true,
    )

    build_out = PSI.build!(m; output_dir = mktempdir(; cleanup = true))
    @test build_out == PSI.ModelBuildStatus.BUILT

    container = PSI.get_optimization_container(m)
    hybrid_name = PSY.get_name(hybrid)
    l_op = PSI.get_variable(container, LOpVariable(), PSY.HybridSystem)[hybrid_name]
    thermal = PSY.get_thermal_unit(hybrid)
    storage = PSY.get_storage(hybrid)
    p_th_max = PSY.get_active_power_limits(thermal).max
    p_th_min = PSY.get_active_power_limits(thermal).min
    p_ch_max = PSY.get_input_active_power_limits(storage).max
    p_ds_max = PSY.get_output_active_power_limits(storage).max

    _assert_lop_coefficients(
        PSI.get_constraint(container, HSS.ThermalOnVariableUb(), PSY.HybridSystem, "lop"),
        l_op,
        -p_th_max / l_op_ub_pu,
    )
    _assert_lop_coefficients(
        PSI.get_constraint(container, HSS.ThermalOnVariableLb(), PSY.HybridSystem, "lop"),
        l_op,
        -p_th_min / l_op_ub_pu,
    )
    _assert_lop_coefficients(
        PSI.get_constraint(
            container,
            HSS.BatteryStatusChargeOn(),
            PSY.HybridSystem,
            "lop",
        ),
        l_op,
        -p_ch_max / l_op_ub_pu,
    )
    _assert_lop_coefficients(
        PSI.get_constraint(
            container,
            HSS.BatteryStatusDischargeOn(),
            PSY.HybridSystem,
            "lop",
        ),
        l_op,
        -p_ds_max / l_op_ub_pu,
    )
    tracks_l_op(constraints) = any(
        !iszero(JuMP.normalized_coefficient(constraint, l_op)) for
        constraint in constraints
    )
    @test tracks_l_op(
        PSI.get_constraint(
            container,
            HSS.RenewableActivePowerLimitConstraint(),
            PSY.HybridSystem,
            "lop",
        ),
    )
    @test tracks_l_op(
        PSI.get_constraint(
            container,
            HSS.BatteryBalance(),
            PSY.HybridSystem,
            "energy_ub",
        ),
    )
    @test tracks_l_op(
        PSI.get_constraint(container, HSS.BatteryBalance(), PSY.HybridSystem),
    )

    p_in = PSI.get_variable(container, PSI.ActivePowerInVariable(), PSY.HybridSystem)
    p_out = PSI.get_variable(container, PSI.ActivePowerOutVariable(), PSY.HybridSystem)
    @test JuMP.lower_bound(p_in[hybrid_name, 1]) == 0.0
    @test JuMP.lower_bound(p_out[hybrid_name, 1]) == 0.0

    solve_out = PSI.solve!(m)
    @test solve_out == PSI.RunStatus.SUCCESSFULLY_FINALIZED

    res = PSI.OptimizationProblemResults(m)
    lop_df = PSI.read_variable(res, "LOpVariable__HybridSystem")
    @test :value in propertynames(lop_df)
    # convert_result_to_natural_units(::Type{LOpVariable}) → MW
    lop_mw = Float64(first(lop_df[!, :value]))
    @test lop_mw > 0.0
    @test lop_mw != 1.0 || l_op_ub_pu * base_mw ≈ 1.0
    @test lop_mw <= l_op_ub_pu * base_mw + 1e-6
end

@testset "HybridHostingCapacityDispatch load-only solve LOp > 0" begin
    sys = build_system(PSISystems, "modified_RTS_GMLC_DA_sys")
    # Match HostingCapacity production: -L_op only wins when injection costs are zero.
    _zero_hosting_operating_costs!(sys)
    bus = get_component(Bus, sys, "Chuhsi")
    base_mw = Float64(PSY.get_base_power(sys))
    l_op_ub_mw = 50.0
    l_op_ub_pu = l_op_ub_mw / base_mw
    load = PowerLoad(;
        name = "hosting_load_only",
        available = true,
        bus = bus,
        active_power = 1.0,
        reactive_power = 0.0,
        base_power = base_mw,
        max_active_power = 1.0,
        max_reactive_power = 0.0,
    )
    hybrid = PSY.HybridSystem(;
        name = "Chuhsi_HostingLoadOnly",
        available = true,
        status = true,
        bus = bus,
        active_power = 0.0,
        reactive_power = 0.0,
        base_power = base_mw,
        operation_cost = PSY.MarketBidCost(nothing),
        thermal_unit = nothing,
        electric_load = load,
        storage = nothing,
        renewable_unit = nothing,
        interconnection_impedance = 0.0 + 0.0im,
        interconnection_rating = l_op_ub_pu,
        input_active_power_limits = (min = 0.0, max = l_op_ub_pu),
        output_active_power_limits = (min = 0.0, max = l_op_ub_pu),
        reactive_power_limits = nothing,
    )
    add_component!(sys, hybrid)

    existing = first(get_components(PowerLoad, sys))
    ts = get_time_series(SingleTimeSeries, existing, "max_active_power")
    data = IS.get_data(ts)
    timestamps = collect(TimeSeries.timestamp(data))
    n = min(48, length(timestamps))
    ones_ta = TimeSeries.TimeArray(timestamps[1:n], ones(n))
    PSY.add_time_series!(
        sys,
        hybrid,
        PSY.SingleTimeSeries("PowerLoad__max_active_power", ones_ta),
    )

    template_uc_dcp = get_uc_dcp_template()
    set_device_model!(template_uc_dcp, _hosting_device_model(l_op_ub_pu))

    m = DecisionModel(
        template_uc_dcp,
        sys;
        optimizer = HiGHS_optimizer,
        store_variable_names = true,
    )
    build_out = PSI.build!(m; output_dir = mktempdir(; cleanup = true))
    @test build_out == PSI.ModelBuildStatus.BUILT
    solve_out = PSI.solve!(m)
    @test solve_out == PSI.RunStatus.SUCCESSFULLY_FINALIZED

    res = PSI.OptimizationProblemResults(m)
    lop_df = PSI.read_variable(res, "LOpVariable__HybridSystem")
    @test :value in propertynames(lop_df)
    lop_mw = Float64(first(lop_df[!, :value]))
    @test lop_mw > 0.0
    @test lop_mw != 1.0
    @test lop_mw <= l_op_ub_mw + 1e-6
end

@testset "HybridHostingCapacityDispatch construction rejects invalid inputs" begin
    sys = build_system(PSISystems, "modified_RTS_GMLC_DA_sys")
    add_hybrid_to_chuhsi_bus!(sys)
    hybrid = first(get_components(HybridSystem, sys))
    l_op_ub_pu = Float64(PSY.get_output_active_power_limits(hybrid).max)

    function _build_hosting_model(sys, device_model)
        template = get_uc_dcp_template()
        set_device_model!(template, device_model)
        m = DecisionModel(
            template,
            sys;
            optimizer = HiGHS_optimizer,
            store_variable_names = true,
        )
        # PSI.build! catches constructor errors and returns FAILED; build_impl! rethrows.
        PSI.set_output_dir!(m, mktempdir(; cleanup = true))
        return PSI.build_impl!(m)
    end

    @test_throws ErrorException _build_hosting_model(
        sys,
        DeviceModel(
            PSY.HybridSystem,
            HybridHostingCapacityDispatch;
            attributes = Dict{String, Any}(
                "cycling" => false,
                "regularization" => false,
                "energy_target" => false,
            ),
        ),
    )
    @test_throws ErrorException _build_hosting_model(sys, _hosting_device_model(0.0))
    @test_throws ErrorException _build_hosting_model(sys, _hosting_device_model(Inf))
    @test_throws ErrorException _build_hosting_model(sys, _hosting_device_model(NaN))
    @test_throws ErrorException _build_hosting_model(
        sys,
        _hosting_device_model(l_op_ub_pu; attributes_extra = Dict("cycling" => true)),
    )
    @test_throws ErrorException _build_hosting_model(
        sys,
        _hosting_device_model(l_op_ub_pu; attributes_extra = Dict("energy_target" => true)),
    )
    @test_throws ErrorException _build_hosting_model(
        sys,
        _hosting_device_model(
            l_op_ub_pu;
            attributes_extra = Dict("regularization" => true),
        ),
    )

    sys_no_load = build_system(PSISystems, "modified_RTS_GMLC_DA_sys")
    bus = get_component(Bus, sys_no_load, "Chuhsi")
    bat = PSY.EnergyReservoirStorage(;
        name = "hosting_no_load_bat",
        available = true,
        bus = bus,
        prime_mover_type = PSY.PrimeMovers.BA,
        storage_technology_type = PSY.StorageTech.OTHER_CHEM,
        storage_capacity = 4.0,
        storage_level_limits = (min = 0.05, max = 1.0),
        initial_storage_capacity_level = 0.5,
        rating = 2.0,
        active_power = 2.0,
        input_active_power_limits = (min = 0.0, max = 2.0),
        output_active_power_limits = (min = 0.0, max = 2.0),
        efficiency = (in = 0.93, out = 0.93),
        reactive_power = 0.0,
        reactive_power_limits = nothing,
        base_power = 100.0,
        operation_cost = PSY.StorageCost(nothing),
    )
    hybrid_no_load = PSY.HybridSystem(;
        name = "Chuhsi_HostingNoLoad",
        available = true,
        status = true,
        bus = bus,
        active_power = 0.0,
        reactive_power = 0.0,
        base_power = 100.0,
        operation_cost = PSY.MarketBidCost(nothing),
        thermal_unit = nothing,
        electric_load = nothing,
        storage = bat,
        renewable_unit = nothing,
        interconnection_impedance = 0.0 + 0.0im,
        interconnection_rating = nothing,
        input_active_power_limits = (min = 0.0, max = 10.0),
        output_active_power_limits = (min = 0.0, max = 10.0),
        reactive_power_limits = nothing,
    )
    add_component!(sys_no_load, hybrid_no_load)
    @test_throws ErrorException _build_hosting_model(
        sys_no_load,
        _hosting_device_model(10.0),
    )
end
