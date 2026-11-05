//
//  LogisticRegression.swift
//  NotifyAISupport
//

import Foundation

/// One observation for a logistic model: features, whether the outcome happened, and how
/// much the observation counts.
package struct LabeledExample: Codable, Hashable, Sendable {
    package var features: [Double]
    package var label: Bool
    package var weight: Double

    package init(features: [Double], label: Bool, weight: Double = 1) {
        self.features = features
        self.label = label
        self.weight = weight
    }
}

/// Several candidates of which the best one decides, e.g. the passages of a note: a note
/// answers a question if one of its passages does. Which passage that is, is not labeled.
package struct LabeledBag: Codable, Hashable, Sendable {
    package var instances: [[Double]]
    package var label: Bool
    package var weight: Double

    package init(instances: [[Double]], label: Bool, weight: Double = 1) {
        self.instances = instances
        self.label = label
        self.weight = weight
    }
}

/// `P(outcome | x) = σ(bias + weights · x)`.
package struct LogisticModel: Codable, Equatable, Sendable {
    package var bias: Double
    package var weights: [Double]

    package init(bias: Double, weights: [Double]) {
        self.bias = bias
        self.weights = weights
    }

    /// A model that knows nothing: every probability is ½.
    package static func uninformed(features: Int) -> Self {
        Self(bias: 0, weights: Array(repeating: 0, count: features))
    }

    package func logit(_ features: [Double]) -> Double {
        zip(weights, features).reduce(bias) { $0 + $1.0 * $1.1 }
    }

    package func probability(_ features: [Double]) -> Double {
        LogisticRegression.sigmoid(logit(features))
    }

    /// The instance of a bag with the highest probability, and that probability.
    package func best(of instances: [[Double]]) -> (index: Int, probability: Double)? {
        let logits = instances.map(logit)
        guard let index = logits.indices.max(by: { logits[$0] < logits[$1] }) else { return nil }
        return (index, LogisticRegression.sigmoid(logits[index]))
    }

    var parameters: [Double] { [bias] + weights }

    init(parameters: [Double]) {
        bias = parameters[0]
        weights = Array(parameters.dropFirst())
    }
}

/// Fits logistic models by maximum a posteriori estimation.
///
/// The loss is the weighted log loss of the examples plus a Gaussian prior around a given
/// model: `Σ wᵢ · logloss(yᵢ, pᵢ) + ½ · precision · ‖θ − θ_prior‖²`, where θ are bias and
/// weights. With the uninformed prior and a small precision this is ridge-regularized
/// logistic regression. With the prior a shipped model and a larger precision, few
/// observations move the model a little and many move it far: what the device learns from
/// one user starts from what was learned offline, and only consistent evidence changes it.
///
/// Newton's method with step halving: the loss is convex, models have few parameters, and
/// it converges in a handful of iterations.
package enum LogisticRegression {
    package static func sigmoid(_ x: Double) -> Double {
        x >= 0 ? 1 / (1 + exp(-x)) : exp(x) / (1 + exp(x))
    }

    package static func fit(
        _ examples: [LabeledExample],
        prior: LogisticModel,
        precision: Double,
        maximumIterations: Int = 100
    ) -> LogisticModel {
        let center = prior.parameters
        var theta = center
        var loss = objective(theta, examples, center: center, precision: precision)
        for _ in 0..<maximumIterations {
            let (gradient, hessian) = derivatives(theta, examples, center: center, precision: precision)
            guard let step = solve(hessian, gradient) else { break }
            var scale = 1.0
            var candidate = theta
            var candidateLoss = loss
            // Halve the step until the loss decreases.
            for _ in 0..<30 {
                candidate = zip(theta, step).map { $0 - scale * $1 }
                candidateLoss = objective(candidate, examples, center: center, precision: precision)
                if candidateLoss <= loss { break }
                scale /= 2
            }
            guard candidateLoss <= loss else { break }
            let change = zip(candidate, theta).map { abs($0 - $1) }.max() ?? 0
            theta = candidate
            loss = candidateLoss
            if change < 1e-9 { break }
        }
        return LogisticModel(parameters: theta)
    }

    /// Fits a model to bags (multiple-instance learning): a bag is positive if its best
    /// instance is. Alternates between choosing each bag's best instance under the current
    /// model and fitting the model to those instances, starting from `prior`.
    package static func fit(
        bags: [LabeledBag],
        prior: LogisticModel,
        precision: Double,
        rounds: Int = 8
    ) -> LogisticModel {
        var model = prior
        var chosen: [Int] = []
        for _ in 0..<rounds {
            let selection = bags.map { model.best(of: $0.instances)?.index ?? 0 }
            if selection == chosen { break }
            chosen = selection
            let examples = zip(bags, selection).compactMap { bag, index -> LabeledExample? in
                guard bag.instances.indices.contains(index) else { return nil }
                return LabeledExample(features: bag.instances[index], label: bag.label, weight: bag.weight)
            }
            model = fit(examples, prior: prior, precision: precision)
        }
        return model
    }

    /// Mean weighted log loss (lower is better); for comparing models on held-out data.
    package static func logLoss(of model: LogisticModel, on examples: [LabeledExample]) -> Double {
        let total = examples.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return 0 }
        return examples.reduce(0) { sum, example in
            sum + example.weight * pointLoss(model.logit(example.features), example.label)
        } / total
    }

    // MARK: - Newton's method

    /// `log(1 + e^z) − y·z`, computed without overflow.
    private static func pointLoss(_ logit: Double, _ label: Bool) -> Double {
        let softplus = logit > 0 ? logit + log1p(exp(-logit)) : log1p(exp(logit))
        return softplus - (label ? logit : 0)
    }

    private static func objective(_ theta: [Double], _ examples: [LabeledExample], center: [Double], precision: Double) -> Double {
        let model = LogisticModel(parameters: theta)
        let data = examples.reduce(0) { $0 + $1.weight * pointLoss(model.logit($1.features), $1.label) }
        let penalty = zip(theta, center).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
        return data + precision / 2 * penalty
    }

    private static func derivatives(
        _ theta: [Double], _ examples: [LabeledExample], center: [Double], precision: Double
    ) -> (gradient: [Double], hessian: [[Double]]) {
        let model = LogisticModel(parameters: theta)
        let count = theta.count
        var gradient = zip(theta, center).map { precision * ($0 - $1) }
        var hessian = (0..<count).map { row in (0..<count).map { $0 == row ? precision : 0 } }
        for example in examples {
            let input = [1] + example.features
            guard input.count == count else { continue }
            let probability = model.probability(example.features)
            let residual = example.weight * (probability - (example.label ? 1 : 0))
            let curvature = example.weight * probability * (1 - probability)
            for row in 0..<count {
                gradient[row] += residual * input[row]
                for column in row..<count {
                    hessian[row][column] += curvature * input[row] * input[column]
                }
            }
        }
        for row in 0..<count {
            for column in 0..<row {
                hessian[row][column] = hessian[column][row]
            }
        }
        return (gradient, hessian)
    }

    /// Solves `a · x = b` by Gaussian elimination with partial pivoting; `nil` if singular.
    static func solve(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        let count = b.count
        var matrix = zip(a, b).map { $0 + [$1] }
        for column in 0..<count {
            guard let pivot = (column..<count).max(by: { abs(matrix[$0][column]) < abs(matrix[$1][column]) }),
                  abs(matrix[pivot][column]) > 1e-12
            else { return nil }
            matrix.swapAt(column, pivot)
            for row in (column + 1)..<count {
                let factor = matrix[row][column] / matrix[column][column]
                for index in column...count {
                    matrix[row][index] -= factor * matrix[column][index]
                }
            }
        }
        var solution = [Double](repeating: 0, count: count)
        for row in stride(from: count - 1, through: 0, by: -1) {
            let known = ((row + 1)..<count).reduce(0) { $0 + matrix[row][$1] * solution[$1] }
            solution[row] = (matrix[row][count] - known) / matrix[row][row]
        }
        return solution
    }
}
