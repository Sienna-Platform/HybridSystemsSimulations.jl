########################### Hybrid Generation Formulations ################################
abstract type AbstractHybridFormulation <: PSI.AbstractDeviceFormulation end
abstract type AbstractHybridFormulationWithReserves <: AbstractHybridFormulation end

"""
    HybridDispatchWithReserves

Device formulation for a hybrid system (single point of common coupling (PCC) with renewable,
thermal, and storage) that participates in both energy and ancillary services markets.
Implements the centralized production cost modeling (PCM) model where the hybrid plant's net
power at the PCC is constrained by ``P_{\\max,\\text{pcc}}`` and ancillary service allocations
(``sb^{\\text{out}}_{p,t}``, ``sb^{\\text{in}}_{p,t}``) are assigned to internal assets (thermal,
renewable, charge, discharge) per the four-quadrant ancillary service model.

Use with a hybrid system in a
[`PowerSimulations.DeviceModel`](@extref PowerSimulations.DeviceModel) for unit commitment
or economic dispatch.

**Variables:**

  - [`PowerSimulations.ActivePowerOutVariable`](@extref PowerSimulations.ActivePowerOutVariable):
    
      + Bounds: [0.0, ``P_{\\max,\\text{pcc}}``]
      + Symbol: ``p^{\\text{out}}_t``

  - [`PowerSimulations.ActivePowerInVariable`](@extref PowerSimulations.ActivePowerInVariable):
    
      + Bounds: [0.0, ``P_{\\max,\\text{pcc}}``]
      + Symbol: ``p^{\\text{in}}_t``

  - [`PowerSimulations.ReservationVariable`](@extref PowerSimulations.ReservationVariable):
    
      + Bounds: {0, 1}
      + Symbol: ``u^{\\text{st}}_t``

  - `ThermalPower`:
    
      + Bounds: [0.0, ``P_{\\max,\\text{th}}``] when on
      + Symbol: ``p^{\\text{th}}_t``

  - [`PowerSimulations.OnVariable`](@extref PowerSimulations.OnVariable):
    
      + Bounds: {0, 1}
      + Symbol: ``u^{\\text{th}}_t``

  - `RenewablePower`:
    
      + Bounds: [0.0, ``P^{*,\\text{re}}_t``]
      + Symbol: ``p^{\\text{re}}_t``

  - `BatteryCharge`:
    
      + Bounds: [0.0, ``P_{\\max,\\text{ch}}``] when charging
      + Symbol: ``p^{\\text{ch}}_t``

  - `BatteryDischarge`:
    
      + Bounds: [0.0, ``P_{\\max,\\text{ds}}``] when discharging
      + Symbol: ``p^{\\text{ds}}_t``

  - [`PowerSimulations.EnergyVariable`](@extref PowerSimulations.EnergyVariable):
    
      + Bounds: [0.0, ``E_{\\max,\\text{st}}``]
      + Symbol: ``e^{\\text{st}}_t``

  - `BatteryStatus`:
    
      + Bounds: {0, 1}
      + Symbol: ``ss^{\\text{st}}_t`` (0 = charge, 1 = discharge)

  - [`ReserveVariableOut`](@ref):
    
      + Bounds: [0.0, ]
      + Symbol: ``sb^{\\text{out}}_t``

  - [`ReserveVariableIn`](@ref):
    
      + Bounds: [0.0, ]
      + Symbol: ``sb^{\\text{in}}_t``

**Time Series Parameters:**

| Parameter | Default Time Series Name |
| :--- | :--- |
| `RenewablePowerTimeSeries` | `"RenewableDispatch__max_active_power"` |
| `ElectricLoadTimeSeries` | `"PowerLoad__max_active_power"` |

**Data requirements:**

  - **Device:** A [`PowerSystems.HybridSystem`](@extref PowerSystems.HybridSystem) with at least
    one of: thermal unit (`PowerSystems.get_thermal_unit`), renewable unit
    (`PowerSystems.get_renewable_unit`), storage (`PowerSystems.get_storage`), and optionally
    electric load (`PowerSystems.get_electric_load`).
  - **Time series:** Each hybrid must have forecast time series attached with the default names
    above (or custom names passed when adding parameters).

**Static Parameters:**

  - ``P_{\\max,\\text{pcc}}`` = `PowerSystems.get_output_active_power_limits(device).max`
  - ``P_{\\max,\\text{th}}`` = `PowerSystems.get_active_power_limits(thermal_unit).max`
  - ``P_{\\min,\\text{th}}`` = `PowerSystems.get_active_power_limits(thermal_unit).min`
  - ``P_{\\max,\\text{ch}}`` = `PowerSystems.get_input_active_power_limits(storage).max`
  - ``P_{\\max,\\text{ds}}`` = `PowerSystems.get_output_active_power_limits(storage).max`
  - ``\\eta_{\\text{ch}}`` = `PowerSystems.get_efficiency(storage).in`
  - ``\\eta_{\\text{ds}}`` = `PowerSystems.get_efficiency(storage).out`
  - ``E_{\\max,\\text{st}}`` =
    `PowerSystems.get_storage_level_limits(storage).max × capacity`
  - ``E^{\\text{st}}_0`` = initial storage energy
  - ``R^{*}_{p,t}`` = ancillary service deployment forecast for service ``p`` at time ``t``
  - ``F_p`` = fraction of ``P_{\\max,\\text{pcc}}`` allowed for service ``p``
  - ``N_p`` = number of periods of compliance for service ``p``

**Expressions:**

Adds ``p^{\\text{out}}_t`` and ``p^{\\text{in}}_t`` to PowerSimulations' `ActivePowerBalance` expression
for use in network balance constraints. When services are present, adds reserve expressions
(`TotalReserveOutUpExpression`, `TotalReserveOutDownExpression`, `TotalReserveInUpExpression`,
`TotalReserveInDownExpression`) and served reserve expressions for tracking deployed reserves.

**Constraints:**

Let ``\\mathcal{T} = \\{1, \\dots, T\\}`` denote the set of time steps.

PCC and status ([`PowerSimulations.InputActivePowerVariableLimitsConstraint`](@extref PowerSimulations.InputActivePowerVariableLimitsConstraint), [`PowerSimulations.OutputActivePowerVariableLimitsConstraint`](@extref PowerSimulations.OutputActivePowerVariableLimitsConstraint), [`StatusOutOn`](@ref), [`StatusInOn`](@ref)):

```math
\\begin{align*}
&  0 \\leq p^{\\text{in}}_t \\leq P_{\\max,\\text{pcc}}, \\quad 0 \\leq p^{\\text{out}}_t \\leq P_{\\max,\\text{pcc}}, \\quad \\forall t \\in \\mathcal{T} \\\\
&  u^{\\text{st}}_t \\in \\{0,1\\} \\quad \\text{(output/input status at PCC)}
\\end{align*}
```

Energy asset balance ([`EnergyAssetBalance`](@ref)):

```math
p^{\\text{th}}_t + p^{\\text{re}}_t + p^{\\text{ds}}_t - p^{\\text{ch}}_t - P^{\\text{ld}}_t = p^{\\text{out}}_t - p^{\\text{in}}_t, \\quad \\forall t \\in \\mathcal{T}
```

Thermal limits ([`ThermalOnVariableUb`](@ref), [`ThermalOnVariableLb`](@ref)):

```math
u^{\\text{th}}_t P_{\\min,\\text{th}} \\leq p^{\\text{th}}_t \\leq u^{\\text{th}}_t P_{\\max,\\text{th}}, \\quad u^{\\text{th}}_t \\in \\{0,1\\}, \\quad \\forall t \\in \\mathcal{T}
```

Renewable limit ([`RenewableActivePowerLimitConstraint`](@ref)):

```math
0 \\leq p^{\\text{re}}_t \\leq P^{*,\\text{re}}_t, \\quad \\forall t \\in \\mathcal{T}
```

Storage charge/discharge status ([`BatteryStatusChargeOn`](@ref), [`BatteryStatusDischargeOn`](@ref)):

```math
\\begin{align*}
&  p^{\\text{ch}}_t \\leq (1 - ss^{\\text{st}}_t) P_{\\max,\\text{ch}}, \\quad p^{\\text{ds}}_t \\leq ss^{\\text{st}}_t P_{\\max,\\text{ds}}, \\quad \\forall t \\in \\mathcal{T} \\\\
&  ss^{\\text{st}}_t \\in \\{0,1\\} \\quad \\text{(0 = charge, 1 = discharge)}
\\end{align*}
```

Storage energy balance ([`BatteryBalance`](@ref)):

```math
e^{\\text{st}}_t = e^{\\text{st}}_{t-1} + \\Delta t \\left( \\eta_{\\text{ch}} p^{\\text{ch}}_t - \\frac{p^{\\text{ds}}_t}{\\eta_{\\text{ds}}} \\right), \\quad \\forall t \\in \\mathcal{T}, \\quad e^{\\text{st}}_0 = E^{\\text{st}}_0
```

When ancillary services are present: [`ThermalReserveLimit`](@ref), [`RenewableReserveLimit`](@ref), [`ChargingReservePowerLimit`](@ref), [`DischargingReservePowerLimit`](@ref), [`ReserveCoverageConstraint`](@ref), [`ReserveCoverageConstraintEndOfPeriod`](@ref), [`HybridReserveAssignmentConstraint`](@ref), [`ReserveBalance`](@ref).

Cycling limits (if `"cycling" => true`), ([`CyclingCharge`](@ref), [`CyclingDischarge`](@ref)):

```math
\\begin{align*}
&  \\eta_{\\text{ch}} \\Delta t \\sum_{t \\in \\mathcal{T}} p^{\\text{ch}}_t \\leq C_{\\text{st}} E_{\\max,\\text{st}} \\\\
&  \\frac{\\Delta t}{\\eta_{\\text{ds}}} \\sum_{t \\in \\mathcal{T}} p^{\\text{ds}}_t \\leq C_{\\text{st}} E_{\\max,\\text{st}}
\\end{align*}
```

End-of-horizon energy target (if `"energy_target" => true`), ([`StateofChargeTargetConstraint`](@ref)):

```math
e^{\\text{st}}_T = E^{\\text{st}}_T
```

Regularization (if `"regularization" => true`): [`ChargeRegularizationConstraint`](@ref), [`DischargeRegularizationConstraint`](@ref).

**Objective:**

Adds cost terms for thermal generation (variable and fixed costs), storage variable O&M,
renewable variable cost, and penalties for energy target deviations (if enabled).
"""
struct HybridDispatchWithReserves <: AbstractHybridFormulationWithReserves end

"""
    HybridEnergyOnlyDispatch

Device formulation for a hybrid system that participates in energy only (no ancillary
services). Net power at the point of common coupling (PCC) is ``p^{\\text{out}}_t - p^{\\text{in}}_t``
from thermal, renewable, discharge, minus charge and load; subject to ``P_{\\max,\\text{pcc}}``
and asset limits.

**Variables:**

  - [`PowerSimulations.ActivePowerOutVariable`](@extref PowerSimulations.ActivePowerOutVariable):
    
      + Bounds: [0.0, ``P_{\\max,\\text{pcc}}``]
      + Symbol: ``p^{\\text{out}}_t``

  - [`PowerSimulations.ActivePowerInVariable`](@extref PowerSimulations.ActivePowerInVariable):
    
      + Bounds: [0.0, ``P_{\\max,\\text{pcc}}``]
      + Symbol: ``p^{\\text{in}}_t``

  - [`PowerSimulations.ReservationVariable`](@extref PowerSimulations.ReservationVariable):
    
      + Bounds: {0, 1}
      + Symbol: ``u^{\\text{st}}_t``

  - `ThermalPower`:
    
      + Bounds: [0.0, ``P_{\\max,\\text{th}}``] when on
      + Symbol: ``p^{\\text{th}}_t``

  - [`PowerSimulations.OnVariable`](@extref PowerSimulations.OnVariable):
    
      + Bounds: {0, 1}
      + Symbol: ``u^{\\text{th}}_t``

  - `RenewablePower`:
    
      + Bounds: [0.0, ``P^{*,\\text{re}}_t``]
      + Symbol: ``p^{\\text{re}}_t``

  - `BatteryCharge`:
    
      + Bounds: [0.0, ``P_{\\max,\\text{ch}}``] when charging
      + Symbol: ``p^{\\text{ch}}_t``

  - `BatteryDischarge`:
    
      + Bounds: [0.0, ``P_{\\max,\\text{ds}}``] when discharging
      + Symbol: ``p^{\\text{ds}}_t``

  - [`PowerSimulations.EnergyVariable`](@extref PowerSimulations.EnergyVariable):
    
      + Bounds: [0.0, ``E_{\\max,\\text{st}}``]
      + Symbol: ``e^{\\text{st}}_t``

  - `BatteryStatus`:
    
      + Bounds: {0, 1}
      + Symbol: ``ss^{\\text{st}}_t`` (0 = charge, 1 = discharge)

**Time Series Parameters:**

| Parameter | Default Time Series Name |
| :--- | :--- |
| `RenewablePowerTimeSeries` | `"RenewableDispatch__max_active_power"` |
| `ElectricLoadTimeSeries` | `"PowerLoad__max_active_power"` |

**Data requirements:**

  - **Device:** A [`PowerSystems.HybridSystem`](@extref PowerSystems.HybridSystem) with at least
    one of: thermal unit (`PowerSystems.get_thermal_unit`), renewable unit
    (`PowerSystems.get_renewable_unit`), storage (`PowerSystems.get_storage`), and optionally
    electric load (`PowerSystems.get_electric_load`).
  - **Time series:** Each hybrid must have forecast time series attached with the default names
    above (or custom names passed when adding parameters).

**Static Parameters:**

  - ``P_{\\max,\\text{pcc}}`` = `PowerSystems.get_output_active_power_limits(device).max`
  - ``P_{\\max,\\text{th}}`` = `PowerSystems.get_active_power_limits(thermal_unit).max`
  - ``P_{\\min,\\text{th}}`` = `PowerSystems.get_active_power_limits(thermal_unit).min`
  - ``P_{\\max,\\text{ch}}`` = `PowerSystems.get_input_active_power_limits(storage).max`
  - ``P_{\\max,\\text{ds}}`` = `PowerSystems.get_output_active_power_limits(storage).max`
  - ``\\eta_{\\text{ch}}`` = `PowerSystems.get_efficiency(storage).in`
  - ``\\eta_{\\text{ds}}`` = `PowerSystems.get_efficiency(storage).out`
  - ``E_{\\max,\\text{st}}`` =
    `PowerSystems.get_storage_level_limits(storage).max × capacity`
  - ``E^{\\text{st}}_0`` = initial storage energy

**Expressions:**

Adds ``p^{\\text{out}}_t`` and ``p^{\\text{in}}_t`` to PowerSimulations' `ActivePowerBalance` expression
for use in network balance constraints.

**Constraints:**

Let ``\\mathcal{T} = \\{1, \\dots, T\\}`` denote the set of time steps.

PCC and status ([`PowerSimulations.InputActivePowerVariableLimitsConstraint`](@extref PowerSimulations.InputActivePowerVariableLimitsConstraint), [`PowerSimulations.OutputActivePowerVariableLimitsConstraint`](@extref PowerSimulations.OutputActivePowerVariableLimitsConstraint), [`StatusOutOn`](@ref), [`StatusInOn`](@ref)):

```math
\\begin{align*}
&  0 \\leq p^{\\text{in}}_t \\leq P_{\\max,\\text{pcc}}, \\quad 0 \\leq p^{\\text{out}}_t \\leq P_{\\max,\\text{pcc}}, \\quad \\forall t \\in \\mathcal{T} \\\\
&  u^{\\text{st}}_t \\in \\{0,1\\} \\quad \\text{(output/input status at PCC)}
\\end{align*}
```

Energy asset balance ([`EnergyAssetBalance`](@ref)):

```math
p^{\\text{th}}_t + p^{\\text{re}}_t + p^{\\text{ds}}_t - p^{\\text{ch}}_t - P^{\\text{ld}}_t = p^{\\text{out}}_t - p^{\\text{in}}_t, \\quad \\forall t \\in \\mathcal{T}
```

Thermal limits ([`ThermalOnVariableUb`](@ref), [`ThermalOnVariableLb`](@ref)):

```math
u^{\\text{th}}_t P_{\\min,\\text{th}} \\leq p^{\\text{th}}_t \\leq u^{\\text{th}}_t P_{\\max,\\text{th}}, \\quad u^{\\text{th}}_t \\in \\{0,1\\}, \\quad \\forall t \\in \\mathcal{T}
```

Renewable limit ([`RenewableActivePowerLimitConstraint`](@ref)):

```math
0 \\leq p^{\\text{re}}_t \\leq P^{*,\\text{re}}_t, \\quad \\forall t \\in \\mathcal{T}
```

Storage charge/discharge status ([`BatteryStatusChargeOn`](@ref), [`BatteryStatusDischargeOn`](@ref)):

```math
\\begin{align*}
&  p^{\\text{ch}}_t \\leq (1 - ss^{\\text{st}}_t) P_{\\max,\\text{ch}}, \\quad p^{\\text{ds}}_t \\leq ss^{\\text{st}}_t P_{\\max,\\text{ds}}, \\quad \\forall t \\in \\mathcal{T} \\\\
&  ss^{\\text{st}}_t \\in \\{0,1\\} \\quad \\text{(0 = charge, 1 = discharge)}
\\end{align*}
```

Storage energy balance ([`BatteryBalance`](@ref)):

```math
e^{\\text{st}}_t = e^{\\text{st}}_{t-1} + \\Delta t \\left( \\eta_{\\text{ch}} p^{\\text{ch}}_t - \\frac{p^{\\text{ds}}_t}{\\eta_{\\text{ds}}} \\right), \\quad \\forall t \\in \\mathcal{T}, \\quad e^{\\text{st}}_0 = E^{\\text{st}}_0
```

Cycling limits (if `"cycling" => true`), ([`CyclingCharge`](@ref), [`CyclingDischarge`](@ref)):

```math
\\begin{align*}
&  \\eta_{\\text{ch}} \\Delta t \\sum_{t \\in \\mathcal{T}} p^{\\text{ch}}_t \\leq C_{\\text{st}} E_{\\max,\\text{st}} \\\\
&  \\frac{\\Delta t}{\\eta_{\\text{ds}}} \\sum_{t \\in \\mathcal{T}} p^{\\text{ds}}_t \\leq C_{\\text{st}} E_{\\max,\\text{st}}
\\end{align*}
```

End-of-horizon energy target (if `"energy_target" => true`), ([`StateofChargeTargetConstraint`](@ref)):

```math
e^{\\text{st}}_T = E^{\\text{st}}_T
```

Regularization (if `"regularization" => true`): [`ChargeRegularizationConstraint`](@ref), [`DischargeRegularizationConstraint`](@ref).

**Objective:**

Adds cost terms for thermal generation (variable and fixed costs), storage variable O&M,
renewable variable cost, and penalties for energy target deviations (if enabled).
"""
struct HybridEnergyOnlyDispatch <: AbstractHybridFormulation end

"""
    HybridHostingCapacityDispatch

Device formulation for hosting-capacity studies that maximize a scalar operating DC load
``L_{\\text{op}}`` ([`SYSTEM_BASE` pu](@extref PowerSystems per_unit)) at each [`PowerSystems.HybridSystem`](@extref PowerSystems.HybridSystem). Must-serve
[`PowerSystems.ElectricLoad`](@extref PowerSystems.ElectricLoad) demand, PCC import/export limits, and the capacities of the onsite
[`PowerSystems.ThermalGen`](@extref PowerSystems.ThermalGen), [`PowerSystems.RenewableGen`](@extref PowerSystems.RenewableGen), and [`PowerSystems.Storage`](@extref PowerSystems.Storage)
subcomponents co-scale with the same decision.
[`PowerSystems.jl`](https://github.com/Sienna-Platform/PowerSystems.jl) subcomponent nameplates are fixed envelopes built at ``L_{\\text{op,ub}}``:

```text
P_ld(t) = σ(t) * L_op
0 ≤ p_in(t), p_out(t) ≤ L_op
p_re(t) ≤ σ_re(t) * (P_re,max / l_op_ub) * L_op
(P_th,min / l_op_ub) * L_op * on(t) ≤ p_th(t) ≤ (P_th,max / l_op_ub) * L_op
p_ch/ds(t) ≤ (P_ch/ds,max / l_op_ub) * L_op
s_min * (E_max * conversion_factor / l_op_ub) * L_op ≤ e(t) ≤
    s_max * (E_max * conversion_factor / l_op_ub) * L_op
```

where ``σ(t)`` is the normalized [`ElectricLoadTimeSeries`](@ref) shape. [`HybridHostingCapacityDispatch`](@ref)
sets the [`ElectricLoadTimeSeries`](@ref) multiplier to `1.0` and scales by ``L_{\\text{op}}``; building the
[`PowerSystems.ElectricLoad`](@extref PowerSystems.ElectricLoad) of the [`PowerSystems.HybridSystem`](@extref PowerSystems.HybridSystem) with `max_active_power = 1.0` remains the recommended
[`PowerSystems.jl`](https://github.com/Sienna-Platform/PowerSystems.jl) setup so the stored series is unit-normalized.
[`StatusOutOn`](@ref) and [`StatusInOn`](@ref) use [`PowerSimulations.ReservationVariable`](@extref PowerSimulations.ReservationVariable) with a big-M from the fixed
[`PowerSimulations.DeviceModel`](@extref PowerSimulations.DeviceModel) attribute `l_op_ub` (not ``u \\cdot L_{\\text{op}}``), also in [`SYSTEM_BASE` pu](@extref PowerSystems per_unit):

```text
p_out(t) ≤ L_op
p_out(t) ≤ u(t) * l_op_ub
p_in(t)  ≤ L_op
p_in(t)  ≤ (1 - u(t)) * l_op_ub
```

The `.min` value of [`PowerSystems.get_active_power_limits`](@extref `PowerSystems.get_active_power_limits-Tuple{T} where T<:Device`)
for the [`PowerSystems.ThermalGen`](@extref PowerSystems.ThermalGen) scales with ``L_{\\text{op}}`` in [`ThermalOnVariableLb`](@ref). The status constraints [`ThermalOnVariableUb`](@ref),
[`ThermalOnVariableLb`](@ref), [`BatteryStatusChargeOn`](@ref), and [`BatteryStatusDischargeOn`](@ref) retain
the fixed envelope nameplates as linear big-M values. The initial [`PowerSimulations.EnergyVariable`](@extref PowerSimulations.EnergyVariable) level of the
[`PowerSystems.Storage`](@extref PowerSystems.Storage) in [`BatteryBalance`](@ref) also co-scales:
``e_0 = s_0 \\left(E_{\\max} \\cdot \\text{conversion\\_factor} / l_{\\text{op,ub}}\\right) L_{\\text{op}}``. These are available-capacity limits;
asset dispatch remains free within them.

Each available [`PowerSystems.HybridSystem`](@extref PowerSystems.HybridSystem) must include a [`PowerSystems.ElectricLoad`](@extref PowerSystems.ElectricLoad).
Unavailable [`PowerSystems.ThermalGen`](@extref PowerSystems.ThermalGen), [`PowerSystems.RenewableGen`](@extref PowerSystems.RenewableGen), [`PowerSystems.Storage`](@extref PowerSystems.Storage), and [`PowerSystems.ElectricLoad`](@extref PowerSystems.ElectricLoad)
subcomponents are skipped. A [`PowerSystems.HybridSystem`](@extref PowerSystems.HybridSystem) with only a [`PowerSystems.ElectricLoad`](@extref PowerSystems.ElectricLoad) is supported
(empty [`PowerSystems.ThermalGen`](@extref PowerSystems.ThermalGen), [`PowerSystems.RenewableGen`](@extref PowerSystems.RenewableGen), and [`PowerSystems.Storage`](@extref PowerSystems.Storage) branches are skipped).

[`ElectricLoadTimeSeries`](@ref) and [`RenewablePowerTimeSeries`](@ref) products with ``L_{\\text{op}}`` require
numeric profile coefficients. Use a one-shot [`PowerSimulations.DecisionModel`](@extref `PowerSimulations.DecisionModel-Union{Tuple{M}, Tuple{PowerSimulations.AbstractProblemTemplate, System, PowerSimulations.Settings}, Tuple{PowerSimulations.AbstractProblemTemplate, System, PowerSimulations.Settings, Union{Nothing, JuMP.Model}}} where M<:PowerSimulations.DecisionProblem`) or
its `rebuild_model=true` setting; recurrent builds with `rebuild_model=false` allocate those profiles as
JuMP variables and are rejected.

**Required [`PowerSimulations.DeviceModel`](@extref PowerSimulations.DeviceModel) attribute:**

  - `"l_op_ub"` — finite, strictly positive upper bound on ``L_{\\text{op}}`` in [`SYSTEM_BASE` pu](@extref PowerSystems per_unit)
    (variable bounds and status big-M)

**Unsupported attributes:** `"cycling"`, `"energy_target"`, and `"regularization"` must be
`false`. `"reservation"` and `"storage_reservation"` remain available. `"l_dc_anchor"` may be set for reporting only
(not used in JuMP).

**Variables:**

  - [`LOpVariable`](@ref): scalar ``L_{\\text{op}} \\in [0, l_{\\text{op,ub}}]`` ([`SYSTEM_BASE` pu](@extref PowerSystems per_unit)) per [`PowerSystems.HybridSystem`](@extref PowerSystems.HybridSystem)
  - [`PowerSimulations.ActivePowerInVariable`](@extref PowerSimulations.ActivePowerInVariable), [`PowerSimulations.ActivePowerOutVariable`](@extref PowerSimulations.ActivePowerOutVariable), and [`PowerSimulations.ReservationVariable`](@extref PowerSimulations.ReservationVariable)
    as in [`HybridEnergyOnlyDispatch`](@ref), plus the optional subcomponent variables
    [`ThermalPower`](@ref), [`PowerSimulations.OnVariable`](@extref PowerSimulations.OnVariable), [`RenewablePower`](@ref), [`BatteryCharge`](@ref),
    [`BatteryDischarge`](@ref), [`PowerSimulations.EnergyVariable`](@extref PowerSimulations.EnergyVariable), and [`BatteryStatus`](@ref)

**Objective:**

Maximize ``L_{\\text{op}}`` ([`PowerSimulations.jl`](https://github.com/Sienna-Platform/PowerSimulations.jl) minimizes, so a negative unit benefit is added). Hosting studies
must zero the [`PowerSystems.OperationalCost`](@extref PowerSystems.OperationalCost) of every [`PowerSystems.ThermalGen`](@extref PowerSystems.ThermalGen), [`PowerSystems.HydroGen`](@extref PowerSystems.HydroGen), [`PowerSystems.RenewableGen`](@extref PowerSystems.RenewableGen),
[`PowerSystems.Storage`](@extref PowerSystems.Storage), and [`PowerSystems.HybridSystem`](@extref PowerSystems.HybridSystem) subcomponent so leftover
costs cannot force ``L_{\\text{op}}^* = 0``. Asset cost terms are omitted for this formulation.
"""
struct HybridHostingCapacityDispatch <: AbstractHybridFormulation end

"""
    HybridFixedDA

Device formulation for a hybrid system with day-ahead (DA) energy bids/offers fixed;
used in multi-step simulations when the real-time (RT) subproblem is solved with
locked DA positions (e.g. merchant co-optimization with "then vs. now" RT adjustment).

**Variables:**

  - [`PowerSimulations.ActivePowerOutVariable`](@extref PowerSimulations.ActivePowerOutVariable):
    
      + Bounds: [0.0, ``P_{\\max,\\text{pcc}}``]
      + Symbol: ``p^{\\text{out}}_t``

  - [`PowerSimulations.ActivePowerInVariable`](@extref PowerSimulations.ActivePowerInVariable):
    
      + Bounds: [0.0, ``P_{\\max,\\text{pcc}}``]
      + Symbol: ``p^{\\text{in}}_t``

  - `TotalReserve` (if services present):
    
      + Bounds: [0.0, ]
      + Symbol: total reserve at PCC

**Data requirements:**

  - **Device:** A [`PowerSystems.HybridSystem`](@extref PowerSystems.HybridSystem) with PCC
    limits. Internal asset composition is not modeled in this formulation; only net power at the
    PCC and optional total reserve are used.
  - **Price and horizon data:** Horizon and price data are provided through the merchant
    decision models (e.g. [`MerchantHybridEnergyCase`](@ref),
    [`MerchantHybridCooptimizerCase`](@ref)) using the [`ext` supplemental data
    dictionary](@extref additional_fields) on the system and hybrids as described in their
    docstrings.

**Expressions:**

Adds ``p^{\\text{out}}_t`` and ``p^{\\text{in}}_t`` to PowerSimulations' `ActivePowerBalance` expression
for use in network balance constraints.

**Constraints:**

PCC power limits ([`PowerSimulations.InputActivePowerVariableLimitsConstraint`](@extref PowerSimulations.InputActivePowerVariableLimitsConstraint), [`PowerSimulations.OutputActivePowerVariableLimitsConstraint`](@extref PowerSimulations.OutputActivePowerVariableLimitsConstraint)):

```math
0 \\leq p^{\\text{in}}_t \\leq P_{\\max,\\text{pcc}}, \\quad 0 \\leq p^{\\text{out}}_t \\leq P_{\\max,\\text{pcc}}, \\quad \\forall t \\in \\mathcal{T}
```

When ancillary services are present: [`HybridReserveAssignmentConstraint`](@ref) links component reserves to total reserve at the PCC.
"""
struct HybridFixedDA <: AbstractHybridFormulation end

struct MerchantModelEnergyOnly <: AbstractHybridFormulation end
struct MerchantModelWithReserves <: AbstractHybridFormulationWithReserves end
