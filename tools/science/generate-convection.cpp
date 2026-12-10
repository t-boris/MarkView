// Generate a small 2D Rayleigh–Bénard field using the Boussinesq approximation.
// Build with: clang++ -std=c++17 -O2 tools/science/generate-convection.cpp -o /tmp/markview-convection
// /tmp/markview-convection > MarkView/Views/Appearance/ConvectionFieldData.swift
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <iomanip>
#include <iostream>

namespace {
constexpr int columns = 100;
constexpr int rows = 26;
constexpr double aspect = 4;
constexpr double spacing = 1.0 / (rows - 1);
constexpr double dt = 0.015;
constexpr int steps = 5900;
constexpr double rayleigh = 72000;
constexpr double prandtl = 1.5;
constexpr double pi = 3.141592653589793;
using Grid = std::array<double, columns * rows>;

int at(int x, int y) {
    return y * columns + (x + columns) % columns;
}

double laplacian(const Grid& field, int x, int y) {
    return (field[at(x - 1, y)] + field[at(x + 1, y)] + field[at(x, y - 1)] + field[at(x, y + 1)]
            - 4 * field[at(x, y)]) / (spacing * spacing);
}

double advectiveDerivative(const Grid& field, int x, int y, double u, double w) {
    const double center = field[at(x, y)];
    const double horizontal = u >= 0 ? center - field[at(x - 1, y)] : field[at(x + 1, y)] - center;
    const double vertical = w >= 0 ? center - field[at(x, y - 1)] : field[at(x, y + 1)] - center;
    return (u * horizontal + w * vertical) / spacing;
}

void velocity(const Grid& stream, Grid& horizontal, Grid& vertical) {
    for (int y = 0; y < rows; ++y) {
        const int below = std::max(0, y - 1);
        const int above = std::min(rows - 1, y + 1);
        for (int x = 0; x < columns; ++x) {
            horizontal[at(x, y)] = (stream[at(x, above)] - stream[at(x, below)]) / ((above - below) * spacing);
            vertical[at(x, y)] = (stream[at(x - 1, y)] - stream[at(x + 1, y)]) / (2 * spacing);
        }
    }
}

void solveStream(Grid& stream, const Grid& vorticity) {
    // Periodic sides and impermeable free-slip plates. Relax ∇²ψ = −ω with the prior step as the initial iterate.
    for (int sweep = 0; sweep < 16; ++sweep) {
        for (int y = 1; y < rows - 1; ++y) {
            for (int x = 0; x < columns; ++x) {
                const int i = at(x, y);
                const double target = (stream[at(x - 1, y)] + stream[at(x + 1, y)] +
                                       stream[at(x, y - 1)] + stream[at(x, y + 1)] +
                                       spacing * spacing * vorticity[i]) / 4;
                stream[i] += 1.64 * (target - stream[i]);
            }
        }
    }
}

void writeGrid(const char* name, const Grid& field) {
    std::cout << "      \"" << name << "\": [\n";
    for (int y = 0; y < rows; ++y) {
        std::cout << "        ";
        for (int x = 0; x < columns; ++x) {
            const double value = field[at(x, y)];
            std::cout << (std::abs(value) < 0.000005 ? 0 : value);
            if (x != columns - 1 || y != rows - 1) std::cout << ',';
        }
        std::cout << '\n';
    }
    std::cout << "      ]";
}
}

int main() {
    Grid temperature{}, nextTemperature{}, vorticity{}, nextVorticity{}, stream{}, horizontal{}, vertical{};
    const double viscosity = std::sqrt(prandtl / rayleigh);
    const double diffusivity = 1 / std::sqrt(prandtl * rayleigh);
    for (int y = 0; y < rows; ++y) {
        const double z = y * spacing;
        for (int x = 0; x < columns; ++x) {
            const double angle = 2 * pi * x / columns;
            const double perturbation = 0.060 * std::cos(2 * angle) + 0.021 * std::sin(3 * angle + 0.4)
                                      + 0.012 * std::cos(angle - 0.7);
            // A spatially uneven heater keeps the upwellings and the recirculating cells asymmetric.
            const double hotPlate = 0.86 + 0.09 * std::cos(angle + 0.2) + 0.05 * std::sin(3 * angle - 0.9);
            temperature[at(x, y)] = hotPlate * (1 - z) + std::sin(pi * z) * perturbation;
        }
    }
    nextTemperature = temperature;
    for (int step = 0; step < steps; ++step) {
        solveStream(stream, vorticity);
        velocity(stream, horizontal, vertical);
        for (int y = 1; y < rows - 1; ++y) {
            for (int x = 0; x < columns; ++x) {
                const int i = at(x, y);
                const double u = horizontal[i];
                const double w = vertical[i];
                const double buoyancy = (temperature[at(x + 1, y)] - temperature[at(x - 1, y)]) / (2 * spacing);
                nextVorticity[i] = vorticity[i] + dt * (buoyancy + viscosity * laplacian(vorticity, x, y)
                                                        - advectiveDerivative(vorticity, x, y, u, w));
                nextTemperature[i] = temperature[i] + dt * (diffusivity * laplacian(temperature, x, y)
                                                           - advectiveDerivative(temperature, x, y, u, w));
            }
        }
        temperature.swap(nextTemperature);
        vorticity.swap(nextVorticity);
    }
    solveStream(stream, vorticity);
    velocity(stream, horizontal, vertical);

    double peak = 0;
    double divergence = 0;
    for (int y = 1; y < rows - 1; ++y) {
        for (int x = 0; x < columns; ++x) {
            const int i = at(x, y);
            peak = std::max(peak, std::hypot(horizontal[i], vertical[i]));
            const double residual = (horizontal[at(x + 1, y)] - horizontal[at(x - 1, y)]
                                   + vertical[at(x, y + 1)] - vertical[at(x, y - 1)]) / (2 * spacing);
            divergence = std::max(divergence, std::abs(residual));
        }
    }
    const auto range = std::minmax_element(temperature.begin(), temperature.end());
    std::cerr << "peak velocity " << peak << ", max divergence " << divergence
              << ", temperature range " << *range.first << " to " << *range.second << '\n';
    if (!std::isfinite(peak) || peak < 0.01 || peak > 1 || divergence > 1e-8 ||
        *range.first < -1e-5 || *range.second > 1.00001) return EXIT_FAILURE;

    std::cout << std::fixed << std::setprecision(5);
    std::cout << "// Generated by tools/science/generate-convection.cpp.\nenum ConvectionFieldData {\n"
                 "    static let json = \"\"\"\n    {\n      \"columns\": " << columns << ",\n      \"rows\": " << rows
              << ",\n      \"aspect\": " << aspect << ",\n";
    writeGrid("horizontal", horizontal); std::cout << ",\n";
    writeGrid("vertical", vertical); std::cout << ",\n";
    writeGrid("temperature", temperature); std::cout << "\n    }\n    \"\"\"\n}\n";
}
