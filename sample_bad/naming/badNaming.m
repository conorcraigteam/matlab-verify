function total = badNaming(values)
%BADNAMING Local variable is not lowerCamelCase.
arguments
    values (:,1) double
end
arguments (Output)
    total (1,1) double
end
Bad_Total = sum(values);
total = Bad_Total;
end
